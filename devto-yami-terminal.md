---
title: "I built a Mac terminal so I could download a log from the SSH tab I already had open"
published: false
cover_image: https://raw.githubusercontent.com/digkill/YamiTerminal/main/docs/images/devto-yami-terminal.jpg
description: "How a few Tabby freezes led me to build Yami Terminal in Swift, and how its file browser shares an SSH connection with the shell."
tags: swift, macos, opensource, ssh
---

Tabby kept freezing on my Mac. I could go back to Apple’s Terminal, but I’d miss being able to pick a server by name and open an SSH tab. Somewhere between those two apps was the terminal I wanted. I opened Xcode to see how far I could get.

I called it **Yami Terminal**. Tabby uses Electron to run on multiple platforms. I only wanted to build for the Mac, so I picked Swift and AppKit. SwiftTerm handles terminal emulation. Each local tab gets a pseudoterminal and runs my usual login shell, complete with whatever I’ve managed to break in my `.zshrc` that week.

![Puppy Agent running in Yami Terminal, with the local file explorer open on the left](https://yamiterm.com/images/puppy-explorer.webp)

## The log file that’s already right there

Say I’m on a staging server, looking at `/var/log/nginx/error.log`. I want a copy on my Mac. My usual move is to open another local tab and type something like this:

```sh
scp -J bastion staging:/var/log/nginx/error.log ~/Downloads/
```

Perfectly good command. The part that bothers me is that I’ve already picked the server, gone through the bastion, and found the file. My SSH tab knows enough to do the rest.

So in Yami I press **⌘B** in that tab. A file tree opens on the left. I double-click the log, pick Downloads, and watch the transfer at the bottom of the window. Both paths stay visible, which I appreciate whenever I have two different files called `error.log`.

## One SSH connection, two jobs

The interesting bit was getting the shell and the file browser to agree on what “connected” means. An SSH profile describes how to reach a machine. A live SSH session is the connection that actually made it there, with the right key, through the right bastion. The file browser needs the latter.

When Yami starts the interactive OpenSSH process, it gives that tab its own control socket. To list a directory or fetch a file, the app asks OpenSSH for an SFTP channel through that socket. The shell keeps running. The browser inherits the route and authentication from the live connection.

There’s a slightly odd-looking option in the code: `ProxyCommand=/usr/bin/false`. It’s there for the moment when the socket disappears between checking for it and asking for a channel. OpenSSH can otherwise fall back to opening a fresh connection. With that option, the file operation fails and I can reconnect the tab myself. I like knowing that closing a session also closes the file browser’s way into that server. [SFTP implementation on GitHub](https://github.com/digkill/YamiTerminal/blob/main/YamiTerminal/SFTPClient.swift)

## A small feature I kept for local tabs

The local file tree follows `cd`. The status bar also keeps a per-tab directory history, with back and forward arrows borrowed from a web browser. If I go from my project to its build directory, then into a dependency, two clicks take me back to the project. Try doing that with `cd -` twice and you’ll see why the arrows stayed.

Yami Terminal is free and MIT-licensed. The Apple Silicon build runs on macOS 14 or later, and you can open the project in Xcode if you want to change something for your own setup. [Download Yami Terminal](https://yamiterm.com/) · [Source on GitHub](https://github.com/digkill/YamiTerminal)

I’m curious how other people handle that “I need this file on my laptop” moment. Do you reach for `scp` from muscle memory, or do you want a file browser next to the shell?
