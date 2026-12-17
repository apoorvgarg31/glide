<p align="center"><img src=".github/glide.png" width="72" alt=""></p>
<h1 align="center">Glide</h1>
<p align="center">
  <strong>An open-source alternative to <a href="https://openai.com/index/meet-skydive/">OpenAI’s Skydive</a> for Mac.</strong><br>
  Talk to your Mac. Watch it draw the answer right on your screen.
</p>
<p align="center">
  <a href="#install">Install</a> ·
  <a href="#try-it">Try it</a> ·
  <a href="Examples/Test-results.md">Test results</a> ·
  <a href="docs/guide.md">Guide</a>
</p>

[![Glide marks a sunlit wall, diagrams how a web page loads, then adds a note explaining the cache. Play the 12-second demo.](.github/glide-demo.gif)](https://cdn.jsdelivr.net/gh/apoorvgarg31/glide@main/Examples/Glide-Demo.mp4)

<p align="center">
  <a href="https://cdn.jsdelivr.net/gh/apoorvgarg31/glide@main/Examples/Glide-Demo.mp4"><strong>Watch the 12-second demo</strong></a> · Glide 0.5 interface with sample model replies
</p>

## What is Glide?

Glide is a native Mac assistant you can speak or type to. Ask it to open a browser, point to a button or sketch how a website works. Then ask “What does the cache do?” and Glide can write the explanation under the diagram. Click through the drawings to keep working in your app.

**Voice and Text work only with an OpenAI API key.** Glide keeps your key in memory until you quit. Choose **Save to Keychain** to reuse it on this Mac. It uses the key to connect directly to OpenAI. API usage is billed to your project. You can preview the drawings without a key.

## Install

**[Download Glide for Mac](https://github.com/apoorvgarg31/glide/releases/latest/download/Glide-macOS.zip)** · macOS 14 or later · Apple silicon and Intel · No Xcode needed

Unzip the download, move **Glide** to Applications and open it. If you're updating, quit Glide and move the previous copy aside first. The app is locally signed and lacks Apple notarization. If macOS blocks it, keep your security settings in place and build from source below.

[Source installer](https://github.com/apoorvgarg31/glide/releases/latest/download/Glide-Setup.zip) · [Release notes](https://github.com/apoorvgarg31/glide/releases/latest) · [SHA-256 checksums](https://github.com/apoorvgarg31/glide/releases/latest/download/SHA256SUMS.txt)

**From source** · Open [Xcode 26 or later](https://developer.apple.com/xcode/) once to finish setup. Then paste these three lines into Terminal.

```sh
git clone https://github.com/apoorvgarg31/glide.git
cd glide
make run
```

**Prefer a coding agent?** Give it this prompt.

```text
Clone https://github.com/apoorvgarg31/glide into a fresh folder on my Mac.
Check that Xcode 26 or later is ready. Review the Makefile, then run make run.
Leave Glide open for me to enter my own key and grant permissions.
```

<details>
<summary>Download the source installer, update or uninstall</summary>

[Download Glide Setup](https://github.com/apoorvgarg31/glide/releases/latest/download/Glide-Setup.zip), unzip it and double-click **Install Glide.command**. It uses the same build tools, checks the local signature and opens `~/Applications/Glide.app`. It leaves existing installations alone. This preview builds from source without Apple notarization. If macOS blocks the script, keep your security settings in place and use the Terminal steps above.

`make run` opens the app in your project folder. To install into your home Applications folder without launching, use `make install`. Quit Glide and move the previous app aside before updating. A new local build may need fresh permissions. To uninstall, choose **… → Setup → Forget** if you saved a key, quit Glide and move the app to the Trash.

[Xcode 26](https://developer.apple.com/documentation/xcode-release-notes/xcode-26-release-notes) requires macOS 15.6 or later. The built app targets macOS 14 and up. Glide uses Swift 6.2 or newer and Apple frameworks.

</details>

## Try it

1. **Set up once.** Allow Microphone, Accessibility and Screen Recording. Glide rechecks automatically. Reopen if macOS asks.
2. **Enter your [OpenAI API key](https://platform.openai.com/api-keys).** Choose **Save to Keychain** if you want Glide to remember it. Click **Done**.
3. **Click Glide at the top of the screen** and speak when you see **Listening**. Click the stop square to finish.

For text commands, open **… → Type a command**. To try Glide without a key, close Setup and choose **… → Preview overlay** or **… → Local commands**.

| Try this | Follow up with |
| --- | --- |
| “Open Safari and go to wikipedia.org.” | “Open another tab.” |
| “Draw how a browser reaches a server, a cache and a database.” | “Add a note explaining the cache.” |
| “Open amazon.co.uk and search for wireless headphones.” | “Now search for wireless earbuds.” |

Glide shows a short preview in the notch while it prepares an action. For website searches it checks the results page before continuing. If the evidence is unclear, it pauses without sending the search again.

Glide clicks and types automatically for routine tasks. To check each action first, turn on **… → Controls → Review clicks and typing**. Handle passwords, payments and sending messages yourself.

**Press Escape once to cancel a command. Press it twice or click Stop to end a session.**

## What leaves your Mac?

| Mode | What Glide sends to OpenAI |
| --- | --- |
| **Text** | Commands, tool results and main-display images for visual tasks. |
| **Voice** | The same data plus live microphone audio. Anyone nearby can give commands. |
| **Local** | Nothing. A few commands such as `open Calculator` work offline with Mac permissions. |

The optional camera check classifies one frame locally. Glide does not save session transcripts or command histories. [Privacy and permissions](docs/guide.md#limits-and-privacy) · [Optional local key setup](docs/guide.md#start) · [How a request works](docs/guide.md#how-a-request-works)

## Testing and results

Run `make test` for the offline suite. It needs no API key. [Glide 0.6.2 (build 12)](Examples/Test-results.md#glide-062-on-mac) passed 622 checks on Apple silicon.

- **Responsiveness.** Single actions use a shorter model reply. Glide can look for controls while the reply arrives, and clicks can land before the pointer animation finishes. [See the measurements](Examples/Test-results.md#glide-062-on-mac).
- **Website searches.** [Private Chrome tests](Examples/Test-results.md#local-commands-in-private-chrome) covered searches on Amazon UK, YouTube and Google. They tested Local commands without voice planning.
- **Previous release.** Glide 0.5.0 passed 484 checks on the development Mac and 482 on [Apple silicon](https://github.com/apoorvgarg31/glide/actions/runs/49912311106) and [Intel](https://github.com/apoorvgarg31/glide/actions/runs/49917014639) GitHub runners. The two extra checks require Outlook and ChatGPT to be installed.
- **Live Text session.** In four drawing requests, the first words appeared in 765–1,458 ms. The five-node diagram took 2.51 seconds to plan. These are measurements from one session. [See what worked, what didn’t and how to repeat the tests.](Examples/Test-results.md#live-text-session-on-050)
- **Current limits.** Glide uses the main display. Notes may overlap drawings on small screens, and a hand-drawn circle can look oval on a wide display.

## Contribute

[Star Glide](https://github.com/apoorvgarg31/glide) to find it later, [fork it](https://github.com/apoorvgarg31/glide/fork) to try an idea or [report a bug or request a feature](https://github.com/apoorvgarg31/glide/issues/new/choose).

[Contributing](CONTRIBUTING.md) · [Community guidelines](CODE_OF_CONDUCT.md) · [Report a security issue privately](SECURITY.md)

Glide is an independent [MIT-licensed](LICENSE) project. It is unaffiliated with OpenAI. [Skydive and Freefall](docs/guide.md#references) inspired the project.

<p align="center">
  <a href="https://github.com/apoorvgarg31/glide/actions/workflows/checks.yml"><img alt="macOS checks" src="https://github.com/apoorvgarg31/glide/actions/workflows/checks.yml/badge.svg?branch=main"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-6456ce"></a>
  <a href="https://github.com/apoorvgarg31/glide/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/apoorvgarg31/glide?style=flat"></a>
  <a href="https://github.com/apoorvgarg31/glide/fork"><img alt="Fork Glide" src="https://img.shields.io/github/forks/apoorvgarg31/glide?style=flat"></a>
</p>
