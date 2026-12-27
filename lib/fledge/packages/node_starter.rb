# frozen_string_literal: true

require "json"

module Fledge
  class Packages
    # The script a package for npm installs as a command, which finds the
    # package of the platform it runs on and starts one program of its app.
    # Where Node can replace itself (process.execve), the script becomes
    # the app. Elsewhere, Windows included, it waits for the app. A script
    # that can't start its app exits with 127 when the app isn't there, and
    # else with 126, as env does (POSIX).
    class NodeStarter
      # What follows the script's constants.
      SCRIPT = <<~'JS'

        function fail(status, message) {
          console.error(`${command}: ${message}`);
          process.exit(status);
        }

        function cannotStart(program, reason) {
          if (!fs.existsSync(program)) fail(127, `the app isn't there: ${program}. Install it again.`);
          fail(126, `can't start the app: ${program} (${reason}). Install it again.`);
        }

        // Node before 26.1 aborts, with a stack trace, when execve fails
        // (nodejs/node pull request 62878), so the script looks first.
        function check(program) {
          try {
            const found = fs.statSync(program);
            if (!found.isFile() || found.size === 0) cannotStart(program, "not a program");
            fs.accessSync(program, fs.constants.X_OK);
          } catch (error) {
            cannotStart(program, error.code);
          }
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
          // Node throws for some programs it can't spawn, and has an event for others.
          let child;
          try {
            child = spawn(program, words, { stdio: "inherit", ...options });
          } catch (error) {
            cannotStart(program, error.code);
          }
          // Ctrl-C reaches both processes, and is the app's to act on.
          process.on("SIGINT", () => {});
          for (const signal of ["SIGTERM", "SIGHUP"]) process.on(signal, () => child.kill(signal));
          // A child with a pid started, and gives the status.
          child.on("error", (error) => child.pid || cannotStart(program, error.code));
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
          try {
            process.execve(program, [program, ...words], process.env);
          } catch (error) {
            cannotStart(program, error.code);
          }
        }

        const name = packages[platform()] || fail(127, `there is no build for ${platform()}.`);
        let folder;
        try {
          folder = path.dirname(require.resolve(`${name}/package.json`));
        } catch {
          fail(127, `the package ${name} isn't installed. Install again, with optional dependencies.`);
        }
        const words = process.argv.slice(2);
        const program = path.join(folder, "app", process.platform === "win32" ? `${file}.exe` : file);
        check(program);
        if (process.platform === "win32") {
          wait(program, words.map(quoted), { argv0: `"${program}"`, windowsVerbatimArguments: true });
        } else if (process.execve) {
          become(program, words);
        } else {
          wait(program, words, {});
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
          "const { spawn } = require(\"node:child_process\");\nconst fs = require(\"node:fs\");\nconst path = require(\"node:path\");\n\n" \
          "#{constants.map { |name, value| "const #{name} = #{JSON.generate(value)};\n" }.join}#{SCRIPT}"
      end
    end
  end
end
