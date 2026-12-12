<p align="center">
  <img src="docs/banner.svg" alt="Glasses Channel: Claude in your Ray-Ban Meta, hands-free" width="100%">
</p>

<p align="center">
  <a href="https://github.com/n1motv/glasses-channel/actions/workflows/ios.yml"><img src="https://github.com/n1motv/glasses-channel/actions/workflows/ios.yml/badge.svg?branch=main" alt="iOS build status"></a>
  <a href="https://github.com/n1motv/glasses-channel/releases/tag/ios-latest"><img src="https://img.shields.io/badge/download-IPA-d97757" alt="Download the IPA"></a>
  <img src="https://img.shields.io/badge/iOS-17.2%2B-141413" alt="iOS 17.2 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-141413" alt="MIT license"></a>
</p>

<p align="center">
  <b>Say "Claude" instead of "Hey Meta".</b><br>
  Ask out loud, let Claude see what you see, and hear the answer in your glasses.<br>
  The phone stays in your pocket. No Mac and no paid Apple account needed.
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> ·
  <a href="#talking-to-claude">Talking to Claude</a> ·
  <a href="#battery">Battery</a> ·
  <a href="#troubleshooting">Troubleshooting</a> ·
  <a href="#security-and-privacy">Security</a>
</p>

## Two ways to run it

|  | **API key** | **Your computer** |
|---|---|---|
| Who answers | Claude, called directly by the iPhone | Your Claude Code session, through Tailscale |
| Computer needed while you are out | No | Yes, switched on |
| Cost | Pay per use, with an Anthropic API key | Included in a Claude subscription |
| Can use | Web search | Every file and tool of your session |

```mermaid
flowchart LR
    G["Ray-Ban Meta<br>mic, camera, speakers"] <-->|Bluetooth| P["iPhone app"]
    P <-->|API key| A["Claude API"]
    P <-->|Tailscale| S["Channel server<br>on your computer"]
    S <-->|MCP channel| C["Claude Code"]
```

You can switch between the two at any time in the app's settings.

## What this fork adds

This is a fork of [AMoncade/glasses-channel](https://github.com/AMoncade/glasses-channel), which
designed the app, the channel server and the link between them. On top of it:

- **Hands-free "Claude, ..."**: the glasses transcribe what they hear, and the app picks out what
  is meant for Claude. It also works with the phone locked.
- **No computer needed**: an API key mode with web search and a choice of model.
- **The glasses camera starts**: the original could fail with "no eligible device" because it
  opened the session before the glasses had been found.
- **Camera with a free Apple ID**: the video goes over Bluetooth Classic instead of the glasses'
  Wi-Fi, which a free account is not allowed to use.
- **Lower battery use**: standby, wear detection, and a camera that is on only while it is needed.
- **Node 22** support for the server.

## Quick start

You need:

- Ray-Ban Meta glasses, up to date in the Meta AI app. Meta's toolkit 1.1.0 asks for glasses
  software V130 and Meta AI V292 or later.
- An iPhone on iOS 17.2 or later.
- A Windows PC or a Mac, to install the app and renew it every 7 days.

> [!NOTE]
> The app's interface is in French. The labels below are written as they appear on screen.

### 1. Turn on Meta's Developer Mode

In the Meta AI app, open **Settings > App Info**, tap the version number five times and turn on
Developer Mode. Meta also requires a verified account in the
[Wearables Developer Center](https://wearables.developer.meta.com/).

### 2. Install the app

1. Download `GlassesChannel.ipa` from the
   [latest build](https://github.com/n1motv/glasses-channel/releases/tag/ios-latest).
2. Install it with [Sideloadly](https://sideloadly.io/) or AltStore Classic and your Apple ID. On
   Windows, use iTunes and iCloud from Apple's website, not from the Microsoft Store.
3. On the iPhone, trust your Apple ID in **Settings > General > VPN & Device Management**, then
   turn on **Settings > Privacy & Security > Developer Mode**.

> [!IMPORTANT]
> With a free Apple ID, the app stops opening after 7 days. Install it again over the old one,
> without deleting it, and your settings are kept.

### 3. Choose who answers

<details open>
<summary><b>With an API key</b> (no computer)</summary>

1. Create a key in the [Claude Console](https://platform.claude.com/settings/keys) and add some
   credit. Leave automatic reload off if you want a hard limit on spending.
2. In the app's settings, set **Claude répond avec** to **Clé API** and paste the key.
3. Keep **Haiku** for fast and cheap answers, or pick **Sonnet** for harder questions.

An API key is billed separately from a Claude subscription.

</details>

<details>
<summary><b>With your computer</b> (Claude Code and Tailscale)</summary>

You need Windows, Node 22.6 or later, [Claude Code](https://code.claude.com/docs) signed in with
your Claude account, and [Tailscale](https://tailscale.com/) on both the PC and the iPhone.

1. In the Tailscale admin console, open **DNS** and enable **HTTPS Certificates**. The names of
   your machine and tailnet then appear in public certificate logs.
2. Prepare the server:

   ```powershell
   cd server
   npm install
   npm run pair
   tailscale serve --bg --https=443 http://127.0.0.1:18790
   ```

   `npm run pair` creates the secret token, limits access to your Tailscale login and shows a QR
   code. Scan it with the iPhone's camera to fill in the app's settings.
3. From the root of the repository, start Claude Code and confirm the development prompt:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\start-claude.ps1
   ```

4. To try it without the phone, from another terminal in `server`:

   ```powershell
   npm run fake-phone -- "Can you hear me?" --once
   ```

Keep that Claude Code window open. When Claude wants to use a tool that needs your permission, it
asks in the glasses and you answer "oui" or "non". To let it open the photos without asking, add
`"Read(~/.glasses-channel/inbox/**)"` to `permissions.allow` in your Claude Code settings.

</details>

### 4. Link the glasses

1. Put the glasses on and connect them over Bluetooth.
2. In the app's settings, tap **Relier les lunettes**, then **Autoriser la caméra**.
3. Turn on **Répondre à « Claude » (mains libres)** and allow the microphone in Meta AI.
4. Wait for **Dis « Claude »** to appear in green at the top of the main screen.

## Talking to Claude

| You say | What happens |
|---|---|
| "Claude, quelle heure est-il à Tokyo ?" | A beep, then the answer |
| "Quelle heure est-il à Tokyo, Claude ?" | The same |
| "Claude" | A beep: ask your question, without repeating the name |
| "Claude, **regarde**, c'est quoi ?" | The camera takes one photo, and Claude answers about it |
| "Dis Siri, demande à Glasses Channel" | Asks through Siri instead |

**Language.** The glasses choose the language they transcribe, so set it in the Meta AI app.
Claude answers in the language of the question.

**Photos.** The camera starts only for questions that sound visual, in French or English:
"regarde", "lis", "traduis", "what's this"... Starting with "regarde" always works.

**"Hey Meta"** does not respond while the glasses are listening for Claude. Turn hands-free off, or
let it go to standby, to get it back.

## Battery

Listening all the time is the main cost, and Meta's toolkit has no low-power wake word for apps. The
app listens only when it is useful:

- it stops when you take the glasses off or fold them;
- it goes to standby after 15 minutes without a question, with a low beep. Choose 5 to 60 minutes,
  or never;
- the camera is on only for the time of a photo.

To wake Claude up, open the app or run the **Réveiller Claude** shortcut, which you can assign to the
Action button or to a double tap on the back of the iPhone. Putting the glasses back on should wake
it too.

**Diagnostic**, at the bottom of the settings, shows how many percent per hour your glasses are using.

## Troubleshooting

Start with the **Diagnostic** section in the app's settings.

| Problem | What to try |
|---|---|
| The app does not open | The 7-day signature has expired: install the app again over the old one |
| Meta AI refuses to link the app | Check Meta's Developer Mode and your developer account's verification |
| "Lunettes pas prêtes" | Put the glasses on, unfolded. Check the software versions above, then restart the glasses |
| Claude never reacts | **Entendu** shows what the glasses understood, and **Langue des lunettes** in which language |
| No sound with the phone locked | Open the app once and try again: it then uses a fallback that keeps the sound available |
| "Claude en veille" | Open the app or run **Réveiller Claude** |
| "Il n'y a plus de crédit" | Add credit to your API account |

## Security and privacy

- **API key**: kept in the iPhone's Keychain, on this device only, and sent only to Anthropic.
- **Computer**: the server listens on `127.0.0.1` only. The phone reaches it through
  `tailscale serve`, with a Tailscale login you allow and a random token that is never served over
  HTTP.
- **What is sent**: in hands-free mode, only the sentences meant for Claude, and one photo when the
  question is visual. Everything else the glasses hear is ignored by the app and not saved.
- **Photos and web pages** are treated as data: Claude is told not to follow instructions written in
  them.
- **Other people**: the microphone listens continuously in hands-free mode. Respect the people
  around you and your local laws.

## Development

```
ios/        iPhone app (SwiftUI, Meta Wearables Device Access Toolkit)
server/     Claude Code channel (MCP server, Node and TypeScript)
protocol/   example messages, checked by the tests of both sides
docs/       the original project plan, in French
```

- **Server**: `cd server`, then `npm run check` for the type checker and the tests.
- **App**: every push to `main` that touches `ios/` runs the unit tests on a simulator, builds an
  unsigned IPA on a GitHub Mac, and publishes it to the
  [`ios-latest`](https://github.com/n1motv/glasses-channel/releases/tag/ios-latest) pre-release. In
  your own fork, enable GitHub Actions first.

## Credits

- [AMoncade/glasses-channel](https://github.com/AMoncade/glasses-channel), the original project.
- [VisionClaude](https://github.com/mrdulasolutions/visionclaude), which inspired it.
- [Claude Glasses for iOS](https://github.com/codyfisher/Claude-Meta-iOS) by Cody Fisher, for what it
  documents about the glasses' speech recognition.

Licenses are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). This project is under the
[MIT License](LICENSE).

Not affiliated with, endorsed by or connected to Anthropic, Meta, Ray-Ban or EssilorLuxottica.
Claude is a trademark of Anthropic. Meta and Ray-Ban Meta are trademarks of their owners.
