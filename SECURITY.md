<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Security policy

## Report a vulnerability privately

Report a vulnerability in Fledge through GitHub's private vulnerability reporting, never on [the forum](https://forum.setdef.com/c/fledge), in an email thread, or anywhere else others can read it:

1. Open [the repository's Security tab](https://github.com/setdef/Fledge/security) and choose **Report a vulnerability**, or go straight to [a new private advisory](https://github.com/setdef/Fledge/security/advisories/new).
2. Fill in the form. Only the project's maintainers can see what you send.

If you aren't sure that a problem is a vulnerability, report it privately anyway.

## What to include

- The Fledge version, from `fledge --version`. When your project lists Fledge in its `Gemfile`, run `bundle exec fledge --version` in the project's folder. When mise installs Fledge and your shell doesn't find `fledge`, run `mise exec -- fledge --version` there.
- Your systems: the operating system and processor you built on, and those the app ran on.
- How to reproduce the problem: the app's `fledge.kdl`, the command you ran, and what happened.

## Which versions get fixes

Every fix comes out in the newest version of Fledge. A version below 1.0.0 gets fixes only while it is the newest.

From 1.0.0 on, some older versions get fixes too, each in a patch release, such as 1.2.1 for 1.2:

- **Each minor version gets bug fixes and security fixes** until the second minor version after it is out. 1.2 gets them until 1.4.0.
- **The last minor version of each major version gets security fixes for longer.** If 1.4 is the last 1.x, it gets bug fixes until 2.1.0, and security fixes until 3.1.0.

So while 2.3 is the newest, a bug fix comes out for 2.3 and 2.2, and a security fix for 2.3, 2.2, and 1.4.

A fix reaches older versions when every entry that its commit adds to [the changelog](CHANGELOG.md) is under **Fixed** or **Security**, and none is marked **Breaking**. A fix committed together with another kind of change, such as a new feature or a change of behavior, comes out in the newest version alone. An older version also goes without a fix that doesn't work with its code. It keeps the release of Ruby it came with, unless your project [chooses another](docs/reference/fledge-kdl.md#ruby).

To get a fix, install [the release](https://github.com/setdef/Fledge/releases) that has it, then build your app again: an app keeps the runtime it was built with. [The README's Compatibility section](README.md#compatibility) lists the systems Fledge builds for.
