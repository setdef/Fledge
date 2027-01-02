# Apps that build other apps

A game engine, a form designer, or a kiosk maker is an app whose users make apps. They have a folder of their work, and no Ruby. This page explains how an app built with Fledge builds another one, and why the way through it looks as it does. [Build an app from another app](../how-to/build-from-an-app.md) has the steps. Here, the app that builds is the engine, and what it builds is a game.

## Running a game and building one

An engine does two things with a game, and only one of them takes Fledge.

To *run* a game, the engine needs nothing more than it has. It is a Ruby with its gems set up, and a game is a Ruby program that uses those gems, so the engine starts its Ruby on the game's `main.rb`. That is how LÖVE plays a folder of Lua, and it is enough for an engine whose players all have the engine.

To *build* a game is to give it to people who don't. The game needs a Ruby, gems, and a launcher of its own, its name and icon, its installers, and perhaps a signature. All of that is `fledge build`'s work, so the engine has Fledge in it.

## A game is a project like any other

An engine could copy itself, put the game in the copy, and call that the game's app. It would be quick, and it is what LÖVE's fused games do. But the copy would have everything of the engine's, such as its editor, and the gems that no game uses. The game could have no gem that the engine lacks, and could be built for no system but the engine's.

So the engine writes what a Ruby developer would: a `Gemfile`, a `Gemfile.lock`, and a `fledge.kdl`. The Fledge in the engine builds the project by the rules by which it builds yours. A person who adds a gem edits the `Gemfile`. One who outgrows the engine can open the folder with a Ruby and `fledge`, and go on. And nothing that you learn about building apps is different for a game.

What the engine adds is what the person lacks. It has gems that were compiled when you built it, on your computer, for the same Ruby. `fledge build` takes those from the app that it is in, so the person doesn't need the compiler that you needed.

## Why an engine has each gem twice

An app has each of its gems unpacked, which is the form that Ruby loads. The `.gem` file that the gem came in is a second copy, and an app that nobody builds from has no use for it, so `fledge build` leaves it out. For an app with Nokogiri and Rainbow on macOS, the archive is 22.5 MB without those files, and 33.7 MB with them.

An engine is the exception. To lock a game's gems, Bundler has to see each one's file, and a person with no network has nowhere else to get it. So `build-tools`, which puts Fledge in an app, keeps the files too. That is the cost of the setting, and the reason to leave it out of an app that only runs what people make.

## Why a signed engine's gems have two SHA-256s

Before Apple notarizes an app, it looks at all the code in it, inside archives too. A gem that its author compiled, such as `sqlite3`, has code in its `.gem` file that you didn't sign, and Apple refuses the app for it. So when Fledge signs a Mac engine, it signs the code in those files too. The file's contents change, and with them its SHA-256.

A lockfile is a list of SHA-256s, and a gem server gives the one of the file that the author published. So a game's lockfile could have either of two for such a gem. If it had the SHA-256 of the engine's file, Bundler would stop the first time that a person adds a gem, since RubyGems.org gives another. It would also be wrong again with the next version of the engine, because a signature holds the time at which it was made.

The published SHA-256 has neither fault. It's the one in your project's `Gemfile.lock`, which ships in the engine, so the engine copies it from there into the game's. The Fledge in the engine then takes the engine's file for it, though the file's SHA-256 is another, and says so. It can't check that file against anything. It doesn't need to: whoever could change a file in your app could as well change the gem that is unpacked beside it.

## Why the program locks the gems as it does

Most of the engine's program is about one file, the game's `Gemfile.lock`. Bundler writes it, as it does for you, and the rest of the program is there so that Bundler writes the same file whatever is on the person's computer.

- **The gems are copied into the game's `vendor/cache`** because Bundler looks there. It also deletes each file there that the game doesn't use, which a copy can stand.
- **Bundler installs into an empty folder** because it writes a gem's SHA-256 only when it installs the gem. In the person's cache it could find the gem installed by an earlier run, and leave the SHA-256 empty, or find another build of it.
- **Extensions aren't compiled** because nothing that Bundler installs here is used. `fledge build` takes the engine's compiled gems, and compiles the rest for the game's Ruby.
- **Bundler doesn't ask a server while the game has the engine's gems alone,** so the first game can be locked with no network. Once a person has added a gem, a server is the only place to get it. Then Bundler takes the SHA-256s that the server gives, and installs nothing.
- **Each of the engine's gems is in the `Gemfile` at its version,** so that adding a gem can't move one of them to a version that the engine has no compiled build of.

## What this can't do

- **Keep the engine's code from people.** A game's app holds your gems as files, as every app does ([What Fledge doesn't do](how-fledge-works.md#what-fledge-doesnt-do)).
- **Build everywhere.** An engine on Linux builds a Windows game as you would, by compiling or with builds that the gems publish. It can't compile a gem for macOS, which takes a Mac.
- **Run the game it built for another system.** As with any app built elsewhere, try it there.
