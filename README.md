# Yami Terminal

**English** · [Русский](README.ru.md)

Yami Terminal is a native terminal for macOS 14 and later. Open a local shell or an SSH connection in a tab and browse its files alongside the terminal. Each local tab runs your login shell in its own pseudoterminal (PTY). Yami Terminal uses AppKit for windows and menus and SwiftTerm for terminal emulation.

## Getting started

[Download Yami Terminal for Apple Silicon](https://yamiterm.com/). If you already have a local build, open `dist/Yami Terminal.app`.

To build from source, open `YamiTerminal.xcodeproj` in Xcode, select the **YamiTerminal** scheme and **My Mac**, then press **⌘R**. Xcode downloads the dependencies on the first build. If Xcode asks for permission to run `SwiftTermBuildInfoPlugin`, the plugin generates version information for SwiftTerm.

Choose **Yami Terminal → Check for Updates…** to compare your installed version with the latest stable tag that has a DMG on yamiterm.com. On Apple Silicon, the download button opens the disk image in your browser. Open the DMG and drag Yami Terminal into Applications to install it.

## Settings and language

Yami Terminal saves your interface language, theme, per-theme fonts and colors, and File Explorer visibility and width in `~/.yami-terminal/settings.json`. Drag the divider to resize the explorer. New local and SSH tabs use the most recent layout, even after you restart the app. When you upgrade from a version that stored appearance and language preferences in macOS defaults, Yami Terminal imports them on first launch.

The interface follows the macOS language by default. To override it, choose **Yami Terminal → Language** and restart the app. Translations live in `YamiTerminal/Localizable.xcstrings`.

## Appearance

Open **Yami Terminal → Settings…** (**⌘,**) to change the monospaced font, style, size, and colors for the selected theme. Changes appear in the preview and in open tabs as you edit. Use the theme reset button to restore its original settings.

**Catppuccin Mocha** is the default. It uses light text, lavender keywords, green strings, peach numbers, blue-gray comments, and pale pink variables. `WARN` is yellow and `ERROR` is red. The theme also defines the 16 standard ANSI colors. [Catppuccin palette](https://catppuccin.com/palette/)

**Ubuntu Terminal** pairs the classic aubergine background (`#300A24`) with light text and the 16 Tango colors. The app bundles Ubuntu Mono in regular, bold, italic, and bold italic. [Ubuntu Mono](https://design.ubuntu.com/font) · [Font license](YamiTerminal/UbuntuMono/LICENCE.txt)

Add words such as `ERROR` or `WARN` to the keyword list to highlight them in regular terminal output. Matching is case-sensitive and applies to whole words. Full-screen programs that use the alternate screen, such as Vim, control their own highlighting.

Under **Settings → Experimental**, enable **Highlight standard folder names** or **Show file icons by extension**. Both start off. Try `ls` or `ls -l` in a local or SSH session. Yami recognizes names such as `Downloads` and `src` in the visible text and draws the same Seti file icons as File Explorer. The marks are visual and stay out of copied text.

## Inline images and links

Programs that support the Kitty graphics protocol, including Codex CLI, can display images directly in the terminal. Each local tab sets `KITTY_WINDOW_ID` to its window number so Codex can detect support.

Click a web link or file path in regular output to open it. In an interactive program that handles mouse input, use **⌘-click** to open the link with macOS. In local tabs, relative file paths resolve from the shell’s working directory.

Drag files or folders from Finder or File Explorer into the terminal to insert their full paths at the cursor. For example, type `ls -l `, drop two files, then press Return. Each path is escaped as a separate argument. Dragging from an SFTP explorer inserts the server path.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘N | Open a new window in your home directory |
| ⌘⌥T | Choose the type of tab to open |
| ⌘T | Open a local tab in the active shell’s working directory |
| ⌘⇧T | Open a new SSH tab |
| ⌘⇧P | Search menu commands and saved SSH profiles. Use ↑/↓ to select, Return to run, or Esc to dismiss. |
| ⌘D / ⌘⇧D | Split the tab side by side / top and bottom |
| ⌘⌥] | Focus the other pane |
| ⌘W | Close the focused pane, or the tab if it has one pane |
| ⌃Tab / ⌃⇧Tab | Switch to the next or previous tab |
| ⌘C / ⌘V | Copy the selection or paste |
| ⌃C | Interrupt the current command |
| ⌘⇧O | Open the active tab’s working directory in Finder |
| ⌘B | Show or hide File Explorer in a local or SSH tab |
| ⌘F | Find text in terminal output |
| ⌘K | Clear scrollback |
| ⌘+ / ⌘− / ⌘0 | Increase, decrease, or reset the font size |

A tab can hold two independent sessions. Split a local shell to open a second shell in its current directory. Splitting an SSH session opens a separate connection using the same profile. Click a pane to focus it. The accent line above its status bar shows where keyboard input goes.

The tab bar is visible from the first window. Click **+** to open a local terminal tab. Right-click or Control-click **+** to start an SSH connection or choose a saved profile. After a connection closes or a shell exits, its output stays in the tab so you can read or copy it.

## Workspaces

Choose **Workspaces → Save Workspace…** to name the layout of the current window. Yami remembers tab order, local working directories, files opened in nano, saved SSH profiles, split positions, the active pane and tab, and which file explorers are visible.

Open a saved name from **Workspaces** or search for it with **⌘⇧P**. Yami opens the layout in a separate window with fresh shell and SSH sessions. Workspaces in the default folder `~/.yami-terminal/workspaces/` appear in the menu. Use **Open Workspace…** for a JSON file saved elsewhere. SSH entries refer to profiles by ID. Passwords and key passphrases stay in Keychain when saved.

## SSH profiles and jump hosts

Press **⌘⇧T** and enter `user@host` or a host alias from `~/.ssh/config`. An address is enough for a quick connection. To save a profile, give it a name. Each profile can specify a port, identity file, key passphrase, and login password. Separate checkboxes let you save the password and passphrase in macOS Keychain. The passphrase unlocks the selected key on your Mac. Connection settings live in `~/.yami-terminal/ssh-profiles.json`.

To connect using a saved profile, open the **SSH** menu or right-click **+** in the tab bar and choose the profile. Each category has its own submenu. Uncategorized profiles appear directly in the menu. To organize a profile, press **⌘⇧T**, select it, enter a category or use the folder button to choose an existing one, then click **Save**.

To connect through a jump host, save the jump host as a profile with its own address and credentials. In the destination profile, select that profile as the jump host. You can chain multiple hops by assigning a jump host to an intermediate profile. Profile changes take effect on the next connection.

You can also enter an OpenSSH jump address manually, such as `user@bastion:2222`, or a comma-separated list of hops. Configure the identity files for those hosts in `~/.ssh/config`.

Click **↻** in the SSH tab header to reconnect the terminal and its SFTP explorer. Saved profiles use their latest route settings. If OpenSSH fails, its message and exit code or signal number remain in the terminal.

## SFTP file transfers

In an SSH tab, press **⌘B** to browse the server from its root directory (`/`). File Explorer uses the SFTP subsystem of the tab’s existing SSH connection.

Use **Go to Folder** in the explorer toolbar or context menu to enter a remote path. Relative paths start at the displayed folder. Use `~` for the SFTP home directory. This changes only the explorer.

The folder button also offers **Follow Terminal Folder** (on by default) and **Show Terminal Folder** for a one-time jump. Yami follows the directory reported by the remote shell via OSC 7. To keep browsing a different folder, turn following off. If your shell doesn’t report its directory, you can still enter a path manually. For Bash or zsh, you can copy [the optional shell hook](extras/yami-osc7.sh) to `~/.yami-osc7.sh` on the server and add `source ~/.yami-osc7.sh` to the remote `~/.bashrc` or `~/.zshrc`.

- **Download** one or more files by dragging them from the SFTP tree to a Finder folder or the desktop. Double-click a single file to choose a destination in a save dialog.
- **Upload** one or more files by dragging them from Finder onto a remote folder, or onto empty space to use the displayed directory. You can also use the up-arrow button or the context menu. Files are sent in order. A failure stops the remaining uploads in that batch. If a file with the same name already exists on the server, the upload stops and the existing file stays intact.
- **Rename** the selected file or folder with **Return** or the context menu. Drag files into a folder to move them within the connection. Hold **⌥ Option** while dragging to copy. If a copy’s name is already in use, it gets a numbered name.
- **Delete** a remote item with **Delete from Server…** in the context menu or **⌘⌫**. The confirmation dialog shows the server and path. Deleting a folder removes its contents, including hidden files. Deleting a symbolic link removes the link itself.

During a transfer, the bottom of the SSH tab shows the filename, source and destination paths, bytes transferred, and a progress bar. A percentage appears when the server reports the file size. After an upload, the explorer expands the destination folder and selects the file. After a download, open local explorers refresh.

## Local File Explorer

Choose **View → Show File Explorer** to open the directory tree beside your shell. It follows the working directory when you run `cd`. Click the arrow beside a folder to expand it, or right-click the folder to switch to it in the terminal. Double-click a file to reveal it in Finder. Use the refresh button above the tree to reload it.

Right-click a file and choose **Open With → nano in Yami Terminal** to edit it in a new tab. Yami Terminal looks for nano from Homebrew or MacPorts, then falls back to `/usr/bin/nano` (Pico on some versions of macOS). The same menu also lists macOS apps that can open the file.

Use the context menu to copy, cut, paste, rename, create folders, or move items to the Trash. Paste on a folder to place items inside it, or on a file or empty space to paste into the containing directory. Press **Return** to rename, drag to a folder to move, or hold **⌥ Option** while dragging to copy. Copies get numbered names when needed. A move reports a conflict if the name is already in use.

### Working directory and history

The status bar in each local tab shows the working directory, the shell or foreground program, and the terminal size in columns and rows.

Click a parent folder in the path to run `cd`, or click the current folder to choose another directory. Navigating this way replaces any unfinished command at the prompt. Right-click a folder in the path to open it in Finder or copy its path.

Use the back and forward arrows beside the path to revisit directories in the current tab. If you go back and then open a new folder, the forward history follows the new route. The clock button lists the last 100 visited directories across tabs. Select one to jump to it. This list is saved in `~/.yami-terminal/navigation-history.json`.

## Customizing the source

- `TerminalAppearance.swift` defines themes and their defaults. `TerminalProfile.swift` applies them and sets the initial 80×24 grid and scrollback depth.
- `ApplicationMenu.swift` defines menus and keyboard shortcuts. The **Support the Project…** menu item opens the project’s DonationAlerts page in the default browser. Its destination is set by `donationURL` in `AppDelegate.swift`.
- `ShellSession.swift` selects the shell from the macOS user account and builds its environment.
- `TerminalWindowController.swift` manages panes in a tab. `TerminalPaneController.swift` connects each terminal view to its process, file explorer, and status bar. `AppDelegate.swift` creates windows and tabs.

Configure your prompt, aliases, and completions in your shell’s startup files. Interactive zsh usually reads `~/.zshrc`.

## License and credits

© 2026 Vitaliy Edifanov · MediaRise.org · alexcatleva@gmail.com

Yami Terminal is available under the MIT License. When redistributing copies or substantial portions of the software, include the copyright and license notices. [Yami Terminal license](LICENSE) · [SwiftTerm license](YamiTerminal/SwiftTerm-LICENSE.txt)

The Catppuccin Mocha colors are available under the MIT License. [Catppuccin license](YamiTerminal/Catppuccin-LICENSE.txt)

File Explorer uses icons from the Seti theme for Visual Studio Code. File name and extension mappings are listed in the project’s association table. [Association table](YamiTerminal/Seti/associations.json) · [Seti theme in VS Code](https://github.com/microsoft/vscode/tree/main/extensions/theme-seti) · [VS Code license](YamiTerminal/Seti/VSCode-LICENSE.txt) · [Seti UI license](YamiTerminal/Seti/ThirdPartyNotices.txt)
