# Using Codex Bridge

[Back to the README](../README.md) · [Français](USAGE.fr.md)

[Projects](#projects-and-history) · [Favorites](#favorites-and-alerts) · [Archives](#archives) · [Plan mode](#plan-mode) · [Terminal](#codex-terminal) · [Images](#messages-and-images) · [Activity](#live-activity) · [Approvals](#questions-and-approvals) · [Files](#commands-and-files) · [Preferences](#notifications-and-preferences)

## Projects and history

Click **+** in the Bridge header or beside **Active conversations**. In **New conversation**, choose a
project or enter its absolute folder path
on the workstation. If the Bridge has unarchived conversations for that folder,
the **Conversation** menu appears. Select one and click **Open conversation**
to return to its history.

Leave **New conversation** selected to start a new thread with an optional name.
The Bridge uses the shared Codex server, starts it when needed and creates the
conversation without an initial prompt.
The project’s Codex configuration determines its model and permissions.

<img src="screenshots/en/mobile-new-conversation.png" alt="Creating a conversation with a project folder and optional name" width="320">

In **New conversation**, search by name or path and select a project. Use **Browse** in the project folder field to explore the Bridge host, even from a phone. You can still edit the path.

In **Preferences → General → Project folders**, paths are saved per host in `project-roots.json`. The default is `~/projects` if it exists. **Existing project** lists visible direct subdirectories only, skipping symbolic links. Use **Browse** to go deeper. An empty list disables suggestions and stored thread discovery.

Conversation search includes nested directories. At startup, when roots change and on manual refresh, Bridge queries the Codex index and caches only metadata in memory. Within favorites and again in the rest of the list, active conversations come first, followed by inactive threads ordered by last activity. Selecting an inactive thread resumes it on the shared Codex server without opening a terminal. **Show earlier messages** pages through history on demand.

The dashboard counts active, inactive and archived conversations separately. Searching does not affect the totals. A loaded session or a running turn that can be interrupted counts as active.

Use the search bar below the Bridge header to find a conversation
by title, project or folder. Select the archive icon at the end of the
search field to view archives with the same search.
Select it again to return to the regular list.

Inside the conversation, **⋮ → Refresh** retrieves recent messages. **Rename** saves a title of up to 80 characters on the Bridge. The title survives a restart. A rename in Codex can replace it.

**Close** removes the thread from the Bridge and clears its custom title. Its history stays on the host and the thread can reappear when the service restarts. Choose **Archive** to keep it organized for later.

## Favorites and alerts

Select the icon to the left of the title to add or remove a favorite.
Hover to preview the star change. You can also use the **⋮** menu. Favorites
have a yellow star and stay at the top on every device, even when offline.
Within each active group, a question, permission request, task result or new
plan step moves its conversation to the top, even with alerts muted. Reading
or answering leaves it there until another conversation in the group receives
a newer alert. This order lasts for the current app session. Other conversations
are sorted by connection status and working folder.
Use **Remove from favorites** to restore the usual order.

Card badges show questions, approvals, plans ready for review, the current step and task results. **Actions required** counts pending requests in unarchived threads. A single thread can have several requests.

## Archives

Open the **⋮** menu at the top right of the card or conversation, then
choose **Archive** or **Unarchive**.
Bridge classification is shared across its devices and persists on the host in
`conversation-catalog.json`, without credentials or transcripts. Bridge archiving
lets ongoing work continue on the workstation.

Sending a new message from the app or terminal restores the conversation.
Reading it, reconnecting or receiving a response from Codex leaves it archived.
Manual unarchiving restarts the configured delay.

**Preferences → General → Conversation archiving** applies to both tracked conversations and indexed Codex history on this host. Set the inactivity period from 1 to 3,650 days and save your choice.

- **Automatic** checks hourly, with 14 days as the default threshold.
- **Manual** applies the same rules when you select **Archive now**.
- **Never** leaves only individual archiving from the conversation menu.

Bridge archiving keeps the original Codex files in place. Switching modes does not restore existing archives.

The Bridge service checks one minute after startup and then hourly, even with
the app closed. It checks local Codex histories to correct timestamps affected
by reconnections or settings changes. By default, after **more than
14 days** without activity, it archives conversations unless they are favorites,
have a running task or are awaiting a response. Archiving a favorite in the app
requires confirmation and removes its star.
If you archive a favorite from the terminal, the Bridge removes its star when
you restore the conversation. A star you add while it is archived stays in
place.

## Plan mode

Try sending `/plan Add project search and outline the tests`. Sending `/plan` alone changes modes without submitting a request.

On compatible shared Codex sessions, switch from **Execute** to **Plan** next to the message field, or type `/plan` followed by your request. Answer any clarification questions in the conversation. When Codex finishes the proposal, **Plan ready for review** appears on its card. Copy the proposal or choose **Refine plan** to continue planning. **Implement plan** starts work in Execution mode using the latest completed proposal. Earlier proposals remain readable.

Switch modes in a connected, unarchived thread on a compatible shared server. Wait for the current turn to finish and resolve any pending requests. During execution, expand the steps panel to see completed, current and remaining work.

## Codex terminal

In an active, unarchived conversation, choose **⋮ → Slash commands · Codex terminal**. On tablets and desktops, the shortcut next to **Send** preserves your draft.

Type `/` in the terminal to see commands for your installation. Try `/status` to check the session, `/model` for model choices or `/permissions` for permissions. Depending on your version you may also see `/compact`, `/review`, `/diff`, `/fork` and `/resume`. File and account actions run on the host.

Typing `/status` in the message field opens the terminal with the command ready. Select **Run /status** to execute it. Other slash commands follow the same path except for `/plan` on compatible sessions.

On desktop, use the physical keyboard for terminal shortcuts. Smaller touchscreens have a shortcut bar below the terminal.

The terminal palette button saves a separate theme on this device. Choose Connectiva to follow the app, or Dracula, Nord, Monokai, Solarized Dark, Solarized Light or GitHub Light.

The terminal requires a CLI supporting `codex resume --remote`. Install Python 3 on macOS and Ubuntu. The native Windows host uses ConPTY. In WSL, follow the Ubuntu instructions. Set `CODEX_BRIDGE_TERMINAL_CODEX_BIN` to select the executable. Older isolated
IDE proxies retain the standard conversation view. Conversations created in
the app use the shared server. Closing the terminal or running `/quit` detaches
this client without stopping the server. Terminal output stays in bounded
memory buffers and the client expires after ten minutes without a connection.
The Bridge does not save terminal transcripts to disk.

[See the Codex interactive command reference](https://developers.openai.com/codex/cli/slash-commands/).

## Messages and images

Replies render Markdown headings, emphasis, lists, code, quotes and tables. Use the copy button in the reply header to keep the Markdown source. Select **Copy code** at the top right of a code block to copy just that snippet, including indentation. Click a link to open it. Hover over the adjacent button to see **Copy URL** and the full address. Clicking the button copies just the address. External images appear as links until you open them.

On macOS and Android, select multiple images with the paperclip. Where supported, paste screenshots one at a time with **Cmd+V**, **Ctrl+V** or **Paste**. Remove unwanted thumbnails before sending. Each message accepts up to eight images totaling 8 MiB, with or without text. **Enter** sends and **Shift+Enter** adds a line.

Hover over a thumbnail of an image viewed by Codex or long press it to see its path.
Click or tap to zoom in. If the original is unavailable, the viewer keeps the thumbnail. Use the zoom controls to fit the image back into the window.

## Live activity

The detail header identifies the project and the model/effort reported by Codex.
While Codex works, an activity bar follows reasoning summaries, tool activity and
automatic approval review. Elapsed time appears when the turn's start is known.
Changing models with `/model` updates the header without restarting a turn.

The bar above the message field also shows when Codex is compacting context. If your session allows it, send a clarification with **Steer Codex** while it works. Stop the turn with the stop button or **⋮ → Interrupt**.

Scroll up to read without new replies moving your place. Select **↓**, send a message or start implementing a plan to resume automatic scrolling.

## Questions and approvals

Open the request in the thread. Pick an option or enter a **Custom answer** for each question, then select **Send answers**.

Review the command, files and requested permissions. Depending on the request, grant access for this turn or session, or decline it. Confirm your response through device authentication. On Linux, use the Codex terminal or the original session.

## Commands and files

Only a command at the very end of the timeline expands by default. When the next card appears, the command collapses and can be reopened manually. Expand previous commands to find an earlier run. In **View command and output**, copy the command and its output separately.

Changed files show a short diff with line numbers and addition/deletion counts.
Select **View full diff** to review the change or **Full file** to read the current file in a read-only dialog.
The file is fetched on demand from the conversation's project on the workstation.
The reader supports UTF-8 text up to 2 MiB inside that project's directory.
Links come from file-change entries, including entries cached before a reconnect.

![Full-file dialog opened from a compact change preview](screenshots/en/desktop-file-modal.png)

## Notifications and preferences

On mobile, select a section from the menu. On tablets, hide the conversation panel to make room for the open thread. On desktop, the list and the conversation stay side by side.

- **General** saves your light or dark theme and device language automatically. Choose English, French, German, Spanish, Italian or Dutch. Project folders and archiving rules apply to the host.
- **Weekly reserve** under **General** sets the minimum percentage to keep. With a 20% reserve, the Bridge pauses new messages when Codex reports 20% or less remaining or when the quota cannot be verified. The setting applies to all clients on this host. Clear the field or enter 0 to turn it off. Ongoing turns and terminal commands may still consume quota. On desktop and larger tablets the ring shows the weekly percentage remaining as reported by Codex. Hover or tap for the reset date and time in your local time zone.
- **Connection** lets you [connect with a URL and token](../README.md#2-connect-the-client) or scan a QR code on Android. Save manual changes. Switching tabs preserves unsaved fields.
- **Notifications and activity** controls Bridge alerts, silent mode on the host and sleep prevention on supported systems. Muting Codex sounds leaves notifications enabled. Eilik robot alerts are independent.
- **Maintenance** lets you restart the service, shut down the app or delete a connection from this device after confirmation. Check the CLI and server versions here. By default the host checks for a stable Codex server update every 24 hours. Select **Update now** for a manual check. Bridge waits for tasks to finish and pending requests to be resolved. It closes its own terminals, runs the update and reopens them on the same conversations, even if the update fails. Unsent terminal input may be lost. Update the CLI separately.
- **Documentation** works offline, even before pairing. Search across chapters, copy commands and view third-party licenses.

**Bridge notifications** applies to all supported devices on this host. Card badges still update when alerts are muted. Allow system notifications on macOS or Android. On Mac they work while the app is running, even when minimized. Android receives live updates in the foreground without Firebase. Background alerts on Android require [Firebase in the app and on the host](#configuration).

<details>
<summary>View tablet preferences and desktop documentation</summary>

![Tablet preferences with language and light or dark mode](screenshots/en/tablet-preferences.png)

![Desktop documentation with contents, search and the built-in guide](screenshots/en/desktop-documentation.png)

</details>

## Run on macOS

The Flutter macOS target uses the same two-pane dashboard. With Flutter and a
complete Xcode installation, run from the repository root:

```bash
scripts/run-macos.sh
```

The launcher uses the existing local backend and private token, injected at
runtime rather than compiled into the app. The local API accepts only loopback
clients and requires the same authentication and signatures as the remote API.
The integrated WireGuard tunnel is Android-specific.

For another development connection, set `CODEX_BRIDGE_DESKTOP_CONFIG_JSON` or
point `CODEX_BRIDGE_DESKTOP_CONFIG` at a private JSON file containing one
connection object or a list of objects. Keep these files outside the repository.

For an **optimized local installation**, run
`python3 scripts/install-macos-local.py --release --launch`. This builds the
macOS client and installs `CodexBridge.app` in Applications (or your own
Applications folder), keeping the previous copy. Subsequent installs keep
the selected build mode. Use `--debug` to switch back to a previously built
debug runner. The launcher reads the local Bridge
profile at startup; credentials remain outside the bundle. An optional private
`~/.config/codex-bridge/desktop.json` overrides the default local connection.
Use `--launch` to open the app and check which Flutter build is running.
While the local launcher is running, it detects updates and transfers the
selected conversation and drafts in memory to the next version.
Only debug mode reuses existing native plugins. Rebuild the debug runner after native changes. Use the distribution workflow for public packages.

## Configuration

Public examples contain no personal deployment identifiers. Device connection
settings are editable in the app and stored in secure storage. The host keeps
its configuration in its user configuration directory, which can be overridden
with `CODEX_BRIDGE_CONFIG_DIR`.

No additional file is needed to build without Firebase. To enable it, copy
`config/example.json` to the ignored `config/local.json`, then enter your own
Firebase Android client settings. Set `CODEX_BRIDGE_BUILD_CONFIG` to use another
file. These four environment variables, supplied together, override that file:

| Variable | Firebase setting |
| --- | --- |
| `CODEX_BRIDGE_FIREBASE_API_KEY` | Android client API key |
| `CODEX_BRIDGE_FIREBASE_APP_ID` | Android app ID |
| `CODEX_BRIDGE_FIREBASE_SENDER_ID` | FCM sender ID |
| `CODEX_BRIDGE_FIREBASE_PROJECT_ID` | Firebase project ID |

Build explicitly without Firebase even when a local configuration exists:

```bash
CODEX_BRIDGE_WITHOUT_FIREBASE=true ./scripts/build-android.sh --release
```

Client settings are embedded in the APK. The **service-account private key**
stays exclusively on the host, in
`~/.config/codex-bridge/firebase-service-account.json`, or the path set with
`CODEX_BRIDGE_FIREBASE_CREDENTIALS`. Never include it in Flutter configuration.
The backend works when this file is absent.
