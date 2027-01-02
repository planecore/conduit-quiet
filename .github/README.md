<p align="center"><img src="../docs/quiet/images/icon.png" width="96" alt=""></p>

<h1 align="center">Conduit Quiet</h1>

<p align="center">A calm app for your own <a href="https://github.com/NousResearch/hermes-agent">Hermes Agent</a>, on iPhone, iPhone Duo, iPad and Mac.</p>

Conduit Quiet is a fork of [Hermes Conduit](https://github.com/kaishi00/hermes-conduit) with a different interface. It
opens on one conversation with your bot, folds the machinery away, and gathers what the bot found, suggests and works
on in a few plain pages. The connection to Hermes, live voice, notifications and phone features are Conduit's own.

![The Mac app: the sidebar and a chat with a bot called Juniper](../docs/quiet/images/mac-chat.png)

<table>
  <tr>
    <td><img src="../docs/quiet/images/duo-chat.png" alt="iPhone Duo, opened: a chat beside the sidebar"></td>
    <td><img src="../docs/quiet/images/duo-feed.png" alt="iPhone Duo, opened: the feed beside the sidebar"></td>
  </tr>
  <tr>
    <td align="center">Chat on iPhone Duo</td>
    <td align="center">Feed on iPhone Duo</td>
  </tr>
</table>

<table>
  <tr>
    <td><img src="../docs/quiet/images/iphone-chat.png" alt="A chat on iPhone 17"></td>
    <td><img src="../docs/quiet/images/iphone-feed.png" alt="The feed on iPhone 17"></td>
    <td><img src="../docs/quiet/images/iphone-goals.png" alt="Goals on iPhone 17"></td>
    <td><img src="../docs/quiet/images/iphone-sidebar.png" alt="The sidebar on iPhone 17"></td>
  </tr>
  <tr>
    <td align="center">Chat</td>
    <td align="center">Feed</td>
    <td align="center">Goals</td>
    <td align="center">Sidebar</td>
  </tr>
</table>

<sub>Juniper, the bowls and Biscuit the cat are made up. They come with the app's debug builds.</sub>

## What it does

**Chat**
- One main chat for each bot, and side chats for everything else.
- Tools, thinking and reviews are one small folded line each. Tap one to see all of it.
- Cards you answer in the chat: options to compare, an order to check, a question, a command to allow. An answered one
  folds to a line, and opens again.
- [Email](#conduit-quiet-mail-the-bot-writes-you-send): the bot writes a draft, and only your tap on Send sends it.
- Suggested replies inside the last message, link previews, and editing a message you already sent.
- Hold the microphone to record a voice message, and let go to send it. One begun from the Lock Screen has Send
  beside Stop.
- Live voice calls on a simple call screen.
- On a Mac, ⌥⇧Space asks your bot something from any app, and its chat is a click away in the menu bar.
- Long jobs run in a chat of their own, and Back returns to where you were.

**Pages**
- **Feed:** what your bots found for you, once a day, as pictures, charts, timelines and lists more than words. You say what you want in it.
- **Ideas:** things the bots offer to do. Start one, or say it isn't for you.
- **Goals:** what a bot is working toward, and how it's going.
- **Library:** pages, files and the small apps your bots build on [a site of yours](#plugins). Pin any of them to the sidebar.

**Bots and settings**
- Hold a bot's picture to talk to another one. Create new bots in the app.
- Each bot's model, thinking, memory and approvals are in one place.
- MCP servers are one list, with a switch for each bot or for all of them.
- Settings follow you between devices, through your own Hermes.

**The bot's browser** (Camofox)
- See the page the bot has open, take over with touch and keyboard, then hand it back.
- The page takes the shape of your screen, with a [small optional plugin](#plugins).

**On each device**
- **iPhone:** the system's tab bar and toolbar, widgets, and Live Activities for long jobs only.
- **iPhone Duo:** its own layout for the cover, the open screen and two apps side by side.
- **Mac:** a real window with a sidebar, a bot panel, menus, shortcuts and a Settings window.
- **Apple Watch:** your bots, their chats and calls.

Light and dark, Dynamic Type and right-to-left languages work throughout.

## How it differs from upstream

| | Hermes Conduit | Conduit Quiet |
| --- | --- | --- |
| Aim | Everything Hermes can do, within reach | One conversation, and little else on screen |
| First screen | Bots, Tasks, Chats and Places | The chat with your bot |
| Steps in a reply | Shown live or folded, as you choose | Always folded, one line each |
| What the bot brings up | Pulse and Inbox | One Feed and one Ideas page for all bots, with Pulse and Inbox in them |
| Look | Several themes, accents and text styles | One look, light or dark |
| Kanban board, Code, Studio, group rooms, guests | Yes | Not shown; use the full interface |
| MCP servers | Each bot's own list | One list for all bots |
| Bot's browser | Bot Screen: the desktop on your host, in a sheet of its own | Camofox: its page in the chat, with live view and control |
| Mac | The iPad app, or a [desktop app](https://github.com/kaishi00/hermes-conduit-desktop) that also runs on Windows and Linux | An app built for the Mac from the same code |
| Install | [App Store](https://apps.apple.com/us/app/hermes-conduit/id6790977764) and TestFlight | Build it yourself with Xcode |
| Notifications | Work out of the box | Need [a relay of your own](#notifications) |

Nothing was taken out. **Settings > Advanced > Use full Conduit UI** brings back upstream's interface, and Quiet never
overwrites the appearance settings you had there.

Quiet needs no change to Hermes or to the
[notifier plugin](https://github.com/kaishi00/hermes-conduit-notifier). Its code lives in folders of its own, and each
edit to an upstream file is small, marked and [listed](../docs/quiet/UPSTREAM_TOUCHES.md), so upstream's updates can be
merged in.

If you want every feature, an App Store install or support, use
[Hermes Conduit](https://github.com/kaishi00/hermes-conduit).

## Get started

You need a Hermes dashboard you can reach, a recent Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and an
Apple developer team.

1. In `Config/Quiet.xcconfig`, set your own `QUIET_BUNDLE_ID` and `QUIET_TEAM`.
2. Generate the project and open it:

       xcodegen generate --spec project.quiet.yml
       open Conduit.xcodeproj

3. Run the **Conduit** scheme on an iPhone or iPad, or **ConduitMac** on a Mac.
4. Sign in to your dashboard. The [plugins](#plugins) below add the rest.

[Building and running](../docs/quiet/README.md) has the details: signing, the Mac app, the push relay, and how to open
the app on sample data without a Hermes host.

## Plugins

All four run on your Hermes host, and all are optional. Chat works without any of them.

| Plugin | What it adds |
| --- | --- |
| [Hermes Conduit Notifier](https://github.com/kaishi00/hermes-conduit-notifier), by upstream | Notifications, live voice, cards and the phone features |
| [Artifacts](https://github.com/planecore/hermes-plugin-artifacts), made for this app and usable without it | A site of your own for what your bots build |
| [Conduit Quiet Browser](https://github.com/planecore/hermes-plugin-conduit-quiet-browser), made for this app | The bot's browser fits your screen |
| [Conduit Quiet Mail](https://github.com/planecore/hermes-plugin-conduit-quiet-mail), made for this app | The bot drafts email, and you send it from the app |

### Artifacts: a home for what your bots build

Ask a bot for a dashboard, a tracker or a page, and it publishes it on a site you host. Everything is private until you
share it. In Conduit Quiet the pages show up in the **Library**, open inside the app and can be pinned to the sidebar.

1. In the app, open **Library** and tap **Install the Artifacts plugin**. Or on the host:

       hermes plugins install planecore/hermes-plugin-artifacts
       hermes plugins enable artifacts

2. Set up its small web server, behind its own login, Cloudflare Access or Tailscale. The
   [plugin's guide](https://github.com/planecore/hermes-plugin-artifacts#set-up-the-server) has each one, or tap
   **Ask your bot to set it up** in the app.
3. Enter the site's address in **Connectors > Artifacts site**.

The app only reads the site. Sharing and deleting stay in the site's own dashboard.

### Conduit Quiet Browser: the bot's browser, in your screen's shape

When a bot browses with [Camofox](https://github.com/jo-inc/camofox-browser), you can watch and take over from the
chat. That needs only Camofox's own viewer, with its address in **Connectors > Bot's browser**
([setup](../docs/quiet/HOST_CONTRACT.md#the-agents-browser)). The plugin adds two things: the page is resized to fit your
screen, and the keyboard opens by itself when a text field is selected.

Open the bot's browser and tap **Fit to screen**. Or on the host:

    hermes plugins install planecore/hermes-plugin-conduit-quiet-browser --enable

It needs Camofox 1.19 or later. Its code is also in [`host/`](../host/hermes-plugin-conduit-quiet-browser).

### Conduit Quiet Mail: the bot writes, you send

The bot can draft an email and answer one it read. It can't send: the plugin has no password and no way to. The draft is a
card in the chat with everyone it goes to, every word and every file. **Send** sends exactly that, from your device,
through iCloud Mail. Your app-specific password stays in the device's Keychain.

Set it up in **Settings > Mail**. The [steps](../docs/quiet/README.md#email-the-bot-writes-you-send) have the plugin and
the password. If your bot also reads your mailbox, read
[what that password lets it do](../docs/quiet/HOST_CONTRACT.md#if-the-agent-can-read-the-mailbox).

### Notifications

Apple only delivers a notification through a server that holds a key from the team that signed the app. Upstream's
server can't send to an app you built, so you run your own copy of it. It's a small Docker container.

1. Install the notifier on your Hermes host:

       hermes plugins install kaishi00/hermes-conduit-notifier --enable
       hermes gateway restart

2. In your Apple developer account, create a key for Apple Push Notifications. Keep the file out of this repository.
3. Run the relay from the notifier's `relay/` folder with that key, on an https address that both your phone and Hermes
   can reach. The [relay steps](../docs/quiet/README.md#notifications-your-own-relay) list the exact files and settings.
4. In the app, open **Settings > Notifications**, enter the relay's address, tap **Save** and turn notifications on.
   Then pick what to hear about: a question, an approval, a finished reply or a failure.

What a notification says is encrypted between your Hermes and your device, so the relay can't read it.

## More

- [What each part is built on](../docs/quiet/PLAN.md)
- [What Quiet reads from Hermes](../docs/quiet/HOST_CONTRACT.md), with the browser and Artifacts setup
- [Upstream files it edits](../docs/quiet/UPSTREAM_TOUCHES.md)
- [Performance](../docs/quiet/PERFORMANCE.md)

This is a personal project. It isn't affiliated with Hermes Conduit or Nous Research. Some parts are only tested on
simulators, and the documents above say which.

## License

[MIT](../LICENSE), like Hermes Conduit, by [kaishi00](https://github.com/kaishi00) and its contributors, whose work
this app is built on.
