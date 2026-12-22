# frozen_string_literal: true

require "json"

module Fledge
  class Packages
    # The script a package for npm installs as a command, which finds the
    # package of the platform it runs on and starts one program of its app.
    # Where Node can replace itself (process.execve), the script becomes
    # the app. Elsewhere, Windows included, it waits for the app.
    class NodeStarter
      # What follows the script's constants.
      SCRIPT = <<~'JS'

        function fail(message) {
          console.error(`${command}: ${message}`);
          process.exit(1);
        }

        // The C library Node runs on picks between the Linux packages, since
        // Yarn 1 installs those of both.
        function platform() {
          const name = `${process.platform}-${process.arch}`;
          if (process.platform !== "linux") return name;
          process.report.excludeNetwork = true;
          return process.report.getReport().header.glibcVersionRuntime ? name : `${name}-musl`;
        }

        // The app's Ruby on Windows expands a wildcard in a word of its command
        // line that isn't in single quotes, so each word is quoted as the
        // gem's script quotes it.
        function quoted(word) {
          const parts = (word.match(/\\+|'+|[^\\'%]*%|[^\\'%]+/g) || []).map((part) => {
            if (part[0] === "\\") return `"${part}${part}"`;
            if (part[0] === "'") return `"${part}"`;
            return `'${part}'`;
          });
          return parts.join("''") || "''";
        }

        function wait(program, words, options) {
          const child = spawn(program, words, { stdio: "inherit", ...options });
          // Ctrl-C reaches both processes, and is the app's to act on.
          process.on("SIGINT", () => {});
          for (const signal of ["SIGTERM", "SIGHUP"]) process.on(signal, () => child.kill(signal));
          child.on("error", (error) => fail(error.message));
          child.on("exit", (status, signal) => {
            if (!signal) process.exit(status);
            process.removeAllListeners(signal);
            process.kill(process.pid, signal);
          });
        }

        function become(program, words) {
          // Node ignores these signals, and the app would inherit that. Node
          // sets a signal back to its default when its last listener goes.
          for (const signal of ["SIGPIPE", "SIGXFSZ"]) {
            process.on(signal, () => {});
            process.removeAllListeners(signal);
          }
          // Node warns that execve is experimental, on the app's terminal.
          process.emitWarning = () => {};
          process.execve(program, [program, ...words], process.env);
        }

        const name = packages[platform()] || fail(`there is no build for ${platform()}.`);
        let folder;
        try {
          folder = path.dirname(require.resolve(`${name}/package.json`));
        } catch {
          fail(`the package ${name} isn't installed. Install again, with optional dependencies.`);
        }
        const words = process.argv.slice(2);
        if (process.platform === "win32") {
          const program = path.join(folder, "app", `${file}.exe`);
          wait(program, words.map(quoted), { argv0: `"${program}"`, windowsVerbatimArguments: true });
        } else if (process.execve) {
          become(path.join(folder, "app", file), words);
        } else {
          wait(path.join(folder, "app", file), words, {});
        }
      JS

      # The script of +command+, which starts the program that is the file
      # +file+ of the app folder, without the .exe Windows adds, in the
      # package that +packages+ names for the platform, by Node's name of it.
      def initialize(command, file, packages)
        @command = command
        @file = file
        @packages = packages
      end

      # The script's text.
      def source
        constants = { "command" => @command, "file" => @file, "packages" => @packages }
        "#!/usr/bin/env node\n// Written by fledge build: starts the app with the words it was given.\n\"use strict\";\n" \
          "const { spawn } = require(\"node:child_process\");\nconst path = require(\"node:path\");\n\n" \
          "#{constants.map { |name, value| "const #{name} = #{JSON.generate(value)};\n" }.join}#{SCRIPT}"
      end
    end
  end
end
