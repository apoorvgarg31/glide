# Using Glide

[Install Glide](../README.md#install) · [Report a bug](https://github.com/apoorvgarg31/glide/issues/new/choose)

## Try it without a key

Close setup with **×**, then open **…** on the notch.

- **Preview overlay** shows two notes and an arrow pointing to the panel. Click through them to keep working. **Clear** dismisses them. The preview uses local UI and does not open the camera, microphone or screen feed.
- **Check camera once** requests access to the built-in camera if necessary. It captures a single photo in memory, stops the camera and uses [Apple Vision](https://developer.apple.com/documentation/vision/vnclassifyimagerequest) for broad scene labels. Labels can be inaccurate. The photo and labels stay on the Mac. A new check requires another button press. Camera access is optional.
- [Sample artwork](../Examples/Ocean-Beach.png) and [sample overlay](../Examples/Glide-Notes.png) show a rooftop scene inspired by [the paused video](https://www.youtube.com/watch?v=-NYwPngJBi8&t=17536s). The illustration was generated separately. The overlay uses test data including a [London observation](https://www.timeanddate.com/weather/uk/london) at 19:20 GMT on 16 December 2026.

## Start

1. The first time you open Glide, allow **Microphone**, **Accessibility** and **Screen Recording**. The last permission can appear as Screen & System Audio Recording. Glide captures no system audio. Setup checks your choices automatically. Reopen if macOS asks.
2. Enter your OpenAI API key. **Save to Keychain** remembers it on this Mac. Otherwise, the field keeps the key in memory until you quit. Select **Done**. Glide stays idle.
3. Click **Glide** under the menu bar and wait for **Listening**. Speak naturally. **… → Type a command** lets you type instead. For a session without the microphone, choose that option while idle. **… → Local commands** works without an OpenAI connection.
4. Click the stop square to end the session. Escape cancels pending work. Double Escape within 0.8 seconds stops the session. Voice stop depends on the model connection.

**… → Setup** lets you change permissions or forget the saved key. To replace a saved key, choose **Forget** first. You can preview drawings with **… → Preview overlay** while idle.

| Mode | Interpretation | What goes to OpenAI |
| --- | --- | --- |
| Voice | One ongoing Realtime conversation with spoken and typed turns | Live microphone audio, commands, tool results and selected main-display images for visual tasks |
| Text | The same conversational tools without microphone access | Commands, tool results and selected main-display images for visual tasks |
| Local | A small offline command grammar | No OpenAI requests. Local display capture and Accessibility are still required |

For optional file-based setup, Glide reads `OPENAI_API_KEY` from its process environment, then the adjacent `.env.local` file containing `OPENAI_API_KEY=...`. Keep that file private. Use a dedicated project folder for this option. If you have an unrelated .env.local in your Applications folder, run Glide in its own folder instead. Finder launches may not inherit terminal variables. These two sources take priority over a saved Glide key. Glide connects directly to OpenAI with your own key. It runs without a browser extension.

### If macOS shows an old permission as enabled

A local build may have the same name and a different [code signing identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). Open **… → Setup** and give it a moment to refresh. If it still shows **Allow**, quit and reopen this exact copy. In **System Settings → Privacy & Security**, check only the affected Glide entry in [Accessibility](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac) or [Screen & System Audio Recording](https://support.apple.com/guide/mac-help/control-access-screen-system-audio-recording-mchld6aa7d23/mac). If the old entry persists, remove that entry, add the current `Glide.app` from its installed location and grant access again. Reopen if prompted. Enter the key after the last restart.

For future development, keeping a consistent Apple Development signing identity across builds avoids the per-build identity changes of ad hoc signing. Running `make test` alone leaves the installed bundle untouched.

## How a request works

- [GPT-Realtime-2.1](https://developers.openai.com/api/docs/models/gpt-realtime-2.1) receives live 24 kHz mono audio directly. [Semantic voice activity detection](https://developers.openai.com/api/docs/guides/realtime-vad) identifies turns. The notch previews the model’s interpretation as it arrives. A correction interrupts pending work. Glide reports the completed step types and flags input that may already have reached the app so the model can adjust the next plan. The model also receives typed commands in the same session.
- [Realtime function calling](https://developers.openai.com/api/docs/guides/realtime-conversations) lets the model send a single action as just an operation and a target. For longer requests it sends a summary and an ordered plan. Both use the [same validation](../Sources/Plan.swift). Glide waits for a completed reply for the current turn before acting.
- For a single search, point or click, Glide can start reading control labels on the Mac as the model replies. It discards the lookup on interruption, checks the active window and reads the controls again if the screen changed. The lookup sends no data to OpenAI.
- The pointer goes straight to its target. A click-through dot shows the path independently. Change **… → Controls → Pointer animation** to **Instant** to hide it. Glide also respects Reduce Motion. Dragging still moves the pointer along the path.
- The Mac builds an in-memory index of apps from the standard Applications and Utilities folders, the user's Applications folder and running regular apps. The index stays local for the session. Unique names and short names resolve to registered bundles. Similar spellings may produce a suggestion. If an app was installed after startup, restart the session to refresh the index.
- For a website search, Glide looks for a single visible search field on an HTTPS page, selects any earlier search and enters the new query. A multiline box must be identified as “Search”. A different placeholder is allowed only when the box already has focus and its name is “Search”. Glide rejects hints such as “Reply” and “Type a message”. If macOS briefly reports no focused control, Glide checks again up to three times. It stops on a different app or field. It compares the text locally before pressing Return once. Online modes can use vision if the field cannot be located before typing.
- After Return, Glide checks the active window for a changed title matching the query on the same site. If the address includes query parameters, one must also match. Glide continues as soon as it has that evidence. It pauses after about three seconds on slow pages, unchanged titles or unclear results. The check cannot judge the relevance of individual results. Search terms, titles and addresses stay out of Glide’s logs.
- The client can activate apps, open visible top-level Home folders, request HTTPS sites in the foreground or default browser, open a blank browser tab and resize a window to the main display's usable space. Browser preferences determine whether a site opens in a tab, a window or an existing tab. Voice navigation accepts public HTTPS hostnames. For direct navigation to a page with a path or query, include the exact HTTPS link as a separate word in the current typed request. Private domains, numeric addresses, credentials, custom ports, fragments, backslashes and percent encoding are rejected. Use public links without private parameters. The browser resolves domains. Glide does not validate the final server address or subsequent redirects. For a new tab, Glide briefly waits for the active browser to report keyboard focus and rechecks it before sending Command-T.
- macOS Accessibility can resolve controls by label. [GPT-6.1 Terra](https://developers.openai.com/api/docs/models/gpt-6.1-terra) handles visual tasks through [Responses computer use](https://developers.openai.com/api/docs/guides/tools-computer-use). A local main-display feed runs at up to 12 fps. Glide excludes its own panels and sends individual images at up to 1,600 pixels wide when needed. The visual model can request one action at a time. It must confirm a visual step before later plan steps can continue. Model confirmation is fallible.
- A plan contains at most 12 steps. Each visual step has a seven-action limit. Error, cancellation, or expired review discards pending steps. The app gives Realtime a tool outcome and progress count for the next turn. A new session starts fresh. Earlier actions cannot be undone by interrupting.
- The Mac synthesizes movement locally. Balanced targets 115 ms for a 600-point trip, Gentle 231 ms, Instant one event. Reduce Motion disables ordinary interpolation. Glide waits for complete arguments before acting. It checks the foreground app and text field for every chunk of Unicode text. It leaves the clipboard alone.

## On-screen answers

Use your own words in Voice or Text. For example, ask Glide to label what you see in two short notes, circle a visible object, draw a freehand line, look up current conditions in a city, or clear the annotations. You can also ask for a process or a branching diagram in ordinary language. The model chooses the content. Glide sets the type, positions the labels and draws the connecting arrows locally.

- One diagram can show two to seven labels. Each label can have a short caption. Start with one root and connect each later item to one earlier item. Branches are supported. Loops and joins with multiple parents are outside this version. The layout switches between horizontal and vertical to fit the space beside the controls. To change the diagram, ask Glide to redraw it.
- Notes appear together. Glide compares the space above and below the marks to reduce overlap. Reduce Motion skips the writing and drawing effects. Reduce Transparency makes the background solid.
- The main-display layer can hold one diagram, three notes and eight drawings. New items replace the oldest when full. It ignores clicks and stays outside Glide’s own screen feed. The artwork is static relative to the display, so pause a video before marking it. Clear, Escape during a session, review of an input action, stopping, and a minute without overlay updates remove the layer.
- Read-only inspection uses one screen image in a [structured response](https://developers.openai.com/api/docs/guides/structured-outputs). It has no input or interaction tools. A local comparison rejects drawings on a changed scene. Interactive tasks still use computer use and can take several model requests.
- Public current-information questions use [OpenAI web search](https://developers.openai.com/api/docs/guides/tools-web-search). This can incur tool charges. Glide sends the query without a screenshot and requires a completed search plus source annotations. Use the source links in the notch to check the answer. A citation does not guarantee accuracy.
- Screenshot requests keep one main-display image in memory. Check the preview before dragging it into another app. Review and send there yourself. All visible content outside Glide can be included. A later visual question or computer action may independently send a fresh screen image to OpenAI.
- A conversational camera step waits for the **Check one frame** button. An active Voice session continues to send microphone audio. Use **… → Check camera once** while idle for a fully local test.
- The source and tests live in this folder. Model-assisted requests require a network connection, your own key and model access. No local startup service or background listener is installed.

## Limits and privacy

Use the main display. Keep the app you want to control in front. Glide can open apps, sites, folders and browser tabs, resize windows, point and scroll automatically. Anyone the mic picks up may influence the session. Use a private workspace and avoid sensitive windows. Captures can include other visible content.

By default, Glide can click, double-click, type into ordinary fields and press Return in a recognized search field without pausing. For example, it can click a search box, type a query and open a result in one command. To review each input first, turn on **… → Controls → Review clicks and typing** before starting. This setting lasts until you quit Glide. In Voice mode you can then allow spoken confirmation of a highlighted click.

Glide still asks you to review drags, other keystrokes, clicks it cannot identify and controls it recognizes as sensitive. Check the target and text before choosing **Run step**. Review expires after 30 seconds. Labels, focus and screen checks can miss mistakes. Take over for passwords, purchases, sending, deletion, security settings and account changes. Press Escape once to cancel pending work or twice to stop. A session ends after 15 minutes or when the display sleeps.

Some apps hide their controls, block synthetic input or use custom text fields. Typing requires an ordinary supported field and a single line of up to 240 UTF-16 units. Glide controls the Mac only. A phone is accessible only through an already connected and authorized mirroring interface, to the extent macOS makes it visible and interactive. Glide does not pair or unlock devices.

Local mode uses a limited English grammar, including `open <app>`, `scroll down`, `point to <label>`, `click <label>`, `type <text>` and `search <query>` on a visible website. Website searches send the query to that site. Local mode has no visual fallback. Voice and Text use the model to interpret natural language.

Glide does not write session traces, transcripts, recordings or screenshots to disk. It retains the expiry timer for traces created by earlier builds until their original 24-hour deadline. A saved API key is held in macOS Keychain. OpenAI usage is billed to your project. Responses requests set `store: false`. Provider retention policies still apply.

## Build and diagnose

`make app` builds for the current Mac’s architecture without launching Glide. No third-party packages are needed. Quit Glide before replacing its bundle. This build is ad hoc signed, so a rebuild can require new Mac permissions.

`make package` creates `.build/Glide-macOS.zip` and its SHA-256 checksum. It includes Apple silicon and Intel binaries, the icon, the license and the legacy trace expiry helper. To check the download in the folder with both files, run `shasum -a 256 -c Glide-macOS.zip.sha256`. The build uses local signing. A public download may be blocked by macOS until it is signed with a Developer ID and notarized.

The test suite checks the notch, text chunks, search controls, disabled transcription and expiry of older trace files. It uses synthetic audio and screen data, simulated service replies, and intercepted app launches and pointer events. It also checks streamed summaries, delayed browser focus, diagram placement, writing and drawing, private camera handling with simulated input, and citation validation. It renders panel images under `.build/` and checks registration for selected installed apps. For an opt-in smoke test that **really opens Calculator** with a simulated model call, run `.build/check --smoke-launch` after `make test`.

### Repeatable speech comparison

After `make test`, run `.build/check --speech-samples` to synthesize three neutral commands with macOS speech synthesis, validate the 24 kHz mono PCM and discard the temporary WAV files. This command does not use a key or network. The sample commands live in [Tests/Replay.swift](../Tests/Replay.swift) and never ship in the Mac app.

The optional `.build/check --compare-voice` uses your existing environment or adjacent local key setup and can make nine billed Realtime requests. It cannot access the app’s temporary key. Only the synthetic audio goes into fresh model sessions. The harness has no desktop executor, live microphone or display feed. It compares Realtime 2.1 at low and minimal effort against [Realtime 2.1 mini](https://developers.openai.com/api/docs/models/gpt-realtime-2.1-mini) at low effort, using the same clips and tool definitions. It checks operation order, the app name, the two note bodies and the hostname. It does not grade image quality, timing before the end of speech or arbitrary follow-ups. The median appears only when all three sample plans pass. Three examples are a smoke test. See [OpenAI’s guidance on effort](https://developers.openai.com/api/docs/guides/voice-prompting) before changing a default.

Read the app’s step types, timings and general failure reasons from the Mac unified log with the command below. These diagnostic messages omit keys, command text, screenshots, app names and website targets. macOS also produces its own system logs.

```sh
/usr/bin/log show --last 15m --style compact --predicate 'process == "Glide" AND subsystem == "local.glide.pilot" AND category == "session"'
```

## References

[Skydive](https://openai.com/index/meet-skydive/) inspired the visible pointer, interruption handling and freshness checks. Its published description includes a live desktop video stream. Glide uses selected images on demand. The timing curve is independently implemented from observations of the Mac client. Glide includes its own source and artwork.

[Freefall](https://github.com/walidboulanouar/freefall/tree/9f629e494186bab87a19731037c3d03981a15d91) inspired separation of [live speech and visual updates](https://github.com/walidboulanouar/freefall/blob/9f629e494186bab87a19731037c3d03981a15d91/src/freefall/live/agent.py#L345-L385) from [Accessibility and visual target resolution](https://github.com/walidboulanouar/freefall/blob/9f629e494186bab87a19731037c3d03981a15d91/src/freefall/live/resolve.py#L253-L265).

Freefall’s [checks after Return](https://github.com/walidboulanouar/freefall/blob/8fc22dd0255aebf05d1aa777dd2920ebdcdd472a/src/freefall/brain/loop.py#L2124-L2152) and [separate feedback and completion timings](https://github.com/walidboulanouar/freefall/blob/8fc22dd0255aebf05d1aa777dd2920ebdcdd472a/BENCHMARKS.md#L39-L50) informed Glide’s local results check and notch preview.
