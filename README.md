<p align="center">
  <img src=".github/glide.png" width="88" alt="">
</p>
<h1 align="center">Glide</h1>
<p align="center"><strong>Talk to your Mac. Watch it move, write and draw.</strong></p>
<p align="center">
  <a href="https://github.com/apoorvgarg31/glide/releases/latest/download/Glide-Setup.zip"><strong>Download Glide Setup ↓</strong></a> ·
  <a href="Examples/Glide-in-Motion.mp4">Watch the 9-second demo</a> ·
  <a href="docs/guide.md">User guide</a>
</p>
<p align="center">
  <a href="https://github.com/apoorvgarg31/glide/actions/workflows/checks.yml"><img alt="macOS checks" src="https://github.com/apoorvgarg31/glide/actions/workflows/checks.yml/badge.svg?branch=main"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-6456ce"></a>
  <a href="https://github.com/apoorvgarg31/glide/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/apoorvgarg31/glide?style=flat"></a>
  <a href="https://github.com/apoorvgarg31/glide/fork"><img alt="Fork Glide" src="https://img.shields.io/github/forks/apoorvgarg31/glide?style=flat"></a>
</p>

Glide is a small, native macOS app. Ask it to open a browser, point to a control, or sketch an idea over the window you're using. Keep talking or typing to refine the result. The drawings let clicks pass through to the app underneath.

[![Glide shows a branching diagram over a rooftop illustration. The app server connects to both a cache and a database.](Examples/Glide-Diagram.png)](Examples/Glide-in-Motion.mp4)

*An example rendered by Glide. [See what happened in the live tests](Examples/Test-results.md#live-text-session-on-050).*

## Install

This early release builds on your Mac. You'll need **Xcode 26 or later** with Swift 6.2 or newer. [Xcode 26](https://developer.apple.com/documentation/xcode-release-notes/xcode-26-release-notes) requires macOS 15.6 or later. The built app targets macOS 14 and up.

1. [Download Glide Setup](https://github.com/apoorvgarg31/glide/releases/latest/download/Glide-Setup.zip) and unzip it.
2. Double-click **Install Glide.command**. It builds Glide, verifies the local signature and opens it from your home Applications folder. It won't replace an existing copy.
3. Click **Preview overlay**. You'll see two notes and an arrow. Click **Clear** to remove them. No key or permissions needed for this preview.

The installer contains source code and a [short build script](Install%20Glide.command). This is a local build, without Apple notarization. If macOS blocks the downloaded script, leave your security settings in place and use the source build below.

<details>
<summary>Build from a checkout, update or uninstall</summary>

Open Xcode once to finish setup. In Terminal, run

```sh
git clone https://github.com/apoorvgarg31/glide.git
cd glide
make test
make run
```

`make run` opens the project copy. To install without launching, use `make install`. For an update, quit Glide and move the previous app aside before installing again. Locally signed builds may need fresh permission grants. To uninstall, quit and move `~/Applications/Glide.app` to the Trash. The [guide](docs/guide.md#trace-a-single-session) covers optional traces.

</details>

## Try a conversation

Choose **Text** or **Voice**. Open **Setup**, enter your own OpenAI API key and grant the requested Mac permissions. API usage is billed to your OpenAI project. Start on a screen without private information.

| Ask Glide | Then try |
| --- | --- |
| “Open Safari and go to wikipedia.org.” | “Open another tab.” |
| “Draw how a browser reaches a server, then a cache or a database.” | “Add a short note explaining the cache.” |
| “Point to the search field.” | “Clear the annotations.” |

Glide can open apps and sites, point and scroll automatically. Review the proposed target before accepting a click, drag, typing or keyboard action. For passwords, purchases and sending messages, take over yourself. **Press Escape twice or click Stop to end a session.**

## What leaves your Mac?

| Mode | Access and data |
| --- | --- |
| **Local** | Limited commands such as `open Calculator`. Uses local screen access and Accessibility. No OpenAI calls. |
| **Text** | Sends commands and tool results to OpenAI. Visual tasks can also send images of the main display. |
| **Voice** | Adds live microphone audio to Text mode. Anyone within earshot can issue commands. |

The key you type stays in memory until you quit. Camera access is optional. **Check camera once** classifies one frame on your Mac. Session traces are off by default. [Read the privacy and permissions guide](docs/guide.md#limits-and-privacy) before turning them on.

## Contribute

[Star Glide](https://github.com/apoorvgarg31/glide) with the **Star** button to find it again. [Fork the project](https://github.com/apoorvgarg31/glide/fork) to try a change, or [report a bug or suggest a feature](https://github.com/apoorvgarg31/glide/issues/new/choose). A small, repeatable example is especially helpful.

[Contributing](CONTRIBUTING.md) · [Community guidelines](CODE_OF_CONDUCT.md) · [Report a security issue privately](SECURITY.md) · [How it works](docs/guide.md#how-a-request-works)

Glide is an independent project released under the [MIT License](LICENSE). Thanks to the [projects that inspired it](docs/guide.md#references).
