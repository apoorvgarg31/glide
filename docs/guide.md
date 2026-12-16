# Using Glide

[Install Glide](../README.md#install) · [Report a bug](https://github.com/apoorvgarg31/glide/issues/new/choose)

## Try it without a key

- **Preview overlay** shows two notes and an arrow pointing to the panel. Click through them to keep working. **Clear** dismisses them. The preview uses local UI and does not open the camera, microphone or screen feed.
- **Check camera once** requests access to the built-in camera if necessary. It captures a single photo in memory, stops the camera and uses [Apple Vision](https://developer.apple.com/documentation/vision/vnclassifyimagerequest) for broad scene labels. Labels can be inaccurate. The photo and labels stay out of the OpenAI client and the trace. A new check requires another button press. Camera access is optional.
- [Sample artwork](../Examples/Ocean-Beach.png) and [sample overlay](../Examples/Glide-Notes.png) show a rooftop scene inspired by [the paused video](https://www.youtube.com/watch?v=-NYwPngJBi8&t=17536s). The illustration was generated separately. The overlay uses test data including a [London observation](https://www.timeanddate.com/weather/uk/london) at 19:20 GMT on 16 December 2026.

## Start

1. Select **Voice** and **Set up voice**. Enter your existing OpenAI API key in the secure field. It stays in memory until the app quits. Never send your key through chat.
2. Grant Glide **Microphone**, **Accessibility** and **Screen Recording**. macOS may label the last one Screen & System Audio Recording. Glide captures no system audio. Reopen if macOS asks. Choose **Check again**.
3. With a non-sensitive workspace visible, choose **Start voice**. Try asking for an app in your own words. Then request two websites and refer to the previous one in a follow-up. You can also ask a question about the visible screen.
4. **Stop** ends the session. Escape cancels pending work. Double Escape within 0.8 seconds stops the session. Voice stop requires a working model connection. Use the button or shortcut for an immediate stop.

| Mode | Interpretation | What goes to OpenAI |
| --- | --- | --- |
| Voice | One ongoing Realtime conversation with spoken and typed turns | Live microphone audio, commands, tool results and selected main-display images for visual tasks |
| Text | The same conversational tools without microphone access | Commands, tool results and selected main-display images for visual tasks |
| Local | A small offline command grammar | No OpenAI requests. Local display capture and Accessibility are still required |

For optional file-based setup, Glide reads `OPENAI_API_KEY` from its process environment, then the adjacent `.env.local` file containing `OPENAI_API_KEY=...`. Keep that file private. Use a dedicated project folder for this option. If you have an unrelated .env.local in your Applications folder, run Glide in its own folder instead. Finder launches may not inherit terminal variables. Glide connects directly to OpenAI with your own key. It runs without a browser extension.

### If macOS shows an old permission as enabled

A local build may have the same name and a different [code signing identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). Choose **Check again** first. If it still shows **Allow**, quit and reopen this exact copy. In **System Settings → Privacy & Security**, check only the affected Glide entry in [Accessibility](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac) or [Screen & System Audio Recording](https://support.apple.com/guide/mac-help/control-access-screen-system-audio-recording-mchld6aa7d23/mac). If the old entry persists, remove that entry, add the current `Glide.app` from its installed location and grant access again. Reopen if prompted. Enter the key after the last restart.

For future development, keeping a consistent Apple Development signing identity across builds avoids the per-build identity changes of ad hoc signing. Running `make test` alone leaves the installed bundle untouched.

## How a request works

- [GPT-Realtime-2.1](https://developers.openai.com/api/docs/models/gpt-realtime-2.1) receives live 24 kHz mono audio directly. [Semantic voice activity detection](https://developers.openai.com/api/docs/guides/realtime-vad) identifies turns. A new instruction can interrupt pending work. The model also receives typed commands in the same session. The panel displays a model summary of the task or a text reply. A summary can differ from what you said.
- [Realtime function calling](https://developers.openai.com/api/docs/guides/realtime-conversations) produces an ordered plan. The client validates complete arguments before the first action. Only the current turn can run. The optional diagnostic transcript plays no role in that decision. [Plan.swift](../Sources/Plan.swift) describes available operations. It contains no app-specific or site-specific workflows.
- The Mac builds an in-memory index of apps from the standard Applications and Utilities folders, the user's Applications folder and running regular apps. The index stays local for the session. Unique names and short names resolve to registered bundles. Similar spellings may produce a suggestion. If an app was installed after startup, restart the session to refresh the index.
- The client can activate apps, open visible top-level Home folders, request HTTPS sites in the foreground or default browser, open a blank browser tab and resize a window to the main display's usable space. Browser preferences determine whether a site opens in a tab, a window or an existing tab. Voice navigation accepts public HTTPS hostnames. For direct navigation to a page with a path or query, include the exact HTTPS link as a separate word in the current typed request. Private domains, numeric addresses, credentials, custom ports, fragments, backslashes and percent encoding are rejected. Use public links without private parameters. The browser resolves domains. Glide does not validate the final server address or subsequent redirects. For a new tab, Glide briefly waits for the active browser to report keyboard focus and rechecks it before sending Command-T.
- macOS Accessibility can resolve controls by label. [GPT-6.1 Terra](https://developers.openai.com/api/docs/models/gpt-6.1-terra) handles visual tasks through [Responses computer use](https://developers.openai.com/api/docs/guides/tools-computer-use). A local main-display feed runs at up to 12 fps. Glide excludes its own panels and sends individual images at up to 1,600 pixels wide when needed. The visual model can request one action at a time. It must confirm a visual step before later plan steps can continue. Model confirmation is fallible.
- A plan contains at most 12 steps. Each visual step has a seven-action limit. Error, cancellation, or expired review discards pending steps. The app gives Realtime a tool outcome and progress count for the next turn. A new session starts fresh. Earlier actions cannot be undone by interrupting.
- The Mac synthesizes movement locally. Balanced targets 115 ms for a 600-point trip, Gentle 231 ms, Instant one event. Reduce Motion disables ordinary interpolation. **First text** measures the first displayable Realtime preview, when available. Glide can display a partial summary but never executes partial arguments. **Plan** measures from requesting a response to receiving a complete model plan, excluding your speaking time and the initial turn detection. **Open**, **Labels**, **Vision** and **Mac** show recent stage times.

## On-screen answers

Use your own words in Voice or Text. For example, ask Glide to label what you see in two short notes, circle a visible object, draw a freehand line, look up current conditions in a city, or clear the annotations. You can also ask for a process or a branching diagram in ordinary language. The model chooses the content. Glide sets the type, positions the labels and draws the connecting arrows locally.

- One diagram can show two to seven labels. Each label can have a short caption. Start with one root and connect each later item to one earlier item. Branches are supported. Loops and joins with multiple parents are outside this version. The layout switches between horizontal and vertical to fit the space beside the controls. To change the diagram, ask Glide to redraw it.
- Notes appear together. Glide compares the space above and below the marks to reduce overlap. Reduce Motion skips the writing and drawing effects. Reduce Transparency makes the background solid.
- The main-display layer can hold one diagram, three notes and eight drawings. New items replace the oldest when full. It ignores clicks and stays outside Glide’s own screen feed. The artwork is static relative to the display, so pause a video before marking it. Clear, Escape during a session, review of an input action, stopping, and a minute without overlay updates remove the layer.
- Read-only inspection uses one screen image in a [structured response](https://developers.openai.com/api/docs/guides/structured-outputs). It has no input or interaction tools. A local comparison rejects drawings on a changed scene. Interactive tasks still use computer use and can take several model requests.
- Public current-information questions use [OpenAI web search](https://developers.openai.com/api/docs/guides/tools-web-search). This can incur tool charges. Glide sends the query without a screenshot and requires a completed search plus source annotations. Use the source links in the panel to check the answer. A citation does not guarantee accuracy.
- Screenshot requests keep one main-display image in memory. Check the preview before dragging it into another app. Review and send there yourself. All visible content outside Glide can be included. A later visual question or computer action may independently send a fresh screen image to OpenAI.
- A conversational camera step waits for the **Check one frame** button. An active Voice session continues to send microphone audio. Use the idle camera button for a fully local test.
- The source and tests live in this folder. Model-assisted requests require a network connection, your own key and model access. No local startup service or background listener is installed.

## Limits and privacy

Use the main display. Keep the app you want to control in front. Opening apps, sites and folders, window resizing, a blank browser tab, pointing, and scrolling can happen automatically. Anyone the mic picks up may influence the session. Use a private workspace and avoid sensitive windows. Captures can include other visible content.

Clicks, drags, typing, and ordinary keystrokes require review. The optional voice confirmation setting applies only to an existing highlighted click. **Run step** confirms the proposed action. Check the actual target and text before accepting. Review expires after 30 seconds. Focus, field and screen comparisons can detect changes but cannot guarantee correctness. Take over for passwords, purchases, sending, deletion, security settings, and account changes. A session ends after 15 minutes or when the display sleeps.

Some apps hide their controls, block synthetic input or use custom text fields. Typing requires an ordinary supported field and a single line of up to 240 UTF-16 units. Glide controls the Mac only. A phone is accessible only through an already connected and authorized mirroring interface, to the extent macOS makes it visible and interactive. Glide does not pair or unlock devices.

Local mode keeps the original limited English commands for offline testing, including `open <app>`, `scroll down`, `point to <label>` and `click <label>`. Voice and Text use the model to interpret natural language.

Glide never saves audio, screenshots or the key entered in the setup field to a trace. OpenAI usage is billed to your project. Responses requests set `store: false`. Provider retention policies still apply.

## Trace a single session

1. Choose a mode, then turn on **Trace next session** before starting. The option is off by default. Switching modes disarms it. The panel shows when a local trace is active. If a connection attempt fails after logging starts, enable tracing again for the next attempt.
2. Give commands normally. In Voice mode, [OpenAI input transcription](https://developers.openai.com/api/docs/guides/realtime-transcription) uses `gpt-transcribe` on the same Realtime connection. It can add cost and can mishear words. The transcript may arrive [before or after the plan](https://developers.openai.com/api/reference/resources/realtime/server-events). The controller never waits for it or executes it.
3. Press **Stop**. Select **Show latest trace** to locate the file in Finder, or **Delete trace** to remove it early. Tracing is off again for the next session.

Each line in the local JSONL file is a timestamped event. Group by `turn` to compare `transcript` or `typed` with `plan`, `planned_step`, `step_completed` and `step_failed`. Step numbers start at one. A planned step can be skipped if an earlier one failed. Milliseconds for a step include any review pause. A transcript that fails or is pending when the session ends has its own event. The trace can include app names, URLs, dictated text, model replies and private content. Use a non-sensitive workspace. Credential filtering is a precaution and cannot recognize every secret in free speech.

Traces are plain text under `~/Library/Logs/Glide.noindex/`. The folder is owner-only (0700), excluded from backups, with files set to 0600. The app never uploads the trace. Anyone with access to your Mac account could read it. The 24 hours start when the session starts. A small local timer for each trace removes its file even if the panel quits. It exits on deletion. If the Mac sleeps, removal can wait until wake. If shutdown, logout or termination interrupts the timer, Glide clears expired files and restores pending timers on its next launch. Copies you make elsewhere have their own lifetime.

## Build and diagnose

`make app` builds for the current Mac’s architecture without launching Glide. No third-party packages are needed. Quit Glide before replacing its bundle. This build is ad hoc signed, so a rebuild can require new Mac permissions.

The test suite checks one-session opt-in, out-of-order transcripts, redaction and expiry using disposable files. It uses synthetic audio and screen data, simulated service replies, and intercepted app launches and pointer events. It also checks streamed summaries, delayed browser focus, diagram placement, writing and drawing, private camera handling with simulated input, and citation validation. It renders panel images under `.build/` and checks registration for selected installed apps. For an opt-in smoke test that **really opens Calculator** with a simulated model call, run `.build/check --smoke-launch` after `make test`.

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
