# Glide test run · 17 December 2026

## Glide 0.6.2 on Mac

Build 12 passed 622 offline checks on Apple silicon. Run `make test` to check the command formats, interrupted replies, search safeguards, pointer events and overlays. The idle notch still measures 146 × 36 points.

The following comparisons used the same Mac. The payload and pointer tests compare builds 10 and 11. Build 12 changed search field recognition. The browser replay used simulated controls and intercepted input.

| Check | Result |
| --- | --- |
| Realtime payload | Voice session setup went from 6,589 to 5,720 bytes. For “why is the sky blue”, sample search arguments took 46 bytes with the single-action format and 100 with a summary and steps. These are JSON sizes. |
| Looking up controls | With an 80 ms simulated scan and a 150 ms head start, the median from completed reply to confirmed results fell from 96 ms to 12 ms across seven pairs. Each search submitted once. A separate replay split the arguments into three chunks. With 40 ms to prepare, the wait fell from 95 ms to 54 ms. With no head start, both took 98 ms. |
| Clicking | For a 600-point move on Balanced, the median time to issue a click went from 119.6 ms to 0.6 ms over nine trials per build. The test intercepted mouse events and kept the animation panel hidden. It also checked double clicks, interruption during a drag and cancellation before a click. |
| Browser replay | 49 search and focus cases and 26 lookup trials passed. Changes to the screen triggered a new scan. A window switch, interrupted reply or secure field prevented input. Two different search hints that failed on build 11 passed on build 12. |
| Installer and archive | The source installer succeeded in a temporary home folder and refused to overwrite the app on a second run. The zip checksum and both signatures verified after extraction. The app and helper each include arm64 and x86_64. Hardware testing used Apple silicon only. |

These comparisons isolate Glide’s work. They exclude speech recognition, model response time, real page loads and display latency.

### Local commands in private Chrome

These checks ran with voice and online planning off. Times start when Glide begins the step. Confirmation measures when Glide recognized the new results page. The search box, page title and visible results were also checked for each successful search.

**Build 12** is the installed build used for the final retest.

| Site and query | Submitted | Confirmed from start |
| --- | ---: | ---: |
| YouTube · openai skydive demo | 393 ms | 517 ms |
| Amazon UK · noise cancelling headphones | 271 ms | 1,053 ms |
| Amazon UK · wireless earbuds | 380 ms | 2,061 ms |
| Google homepage · how rainbows form | 332 ms | CAPTCHA, paused after 3,390 ms |

On Amazon the second search replaced the earlier field and results. Google received the exact query. The field on this visit had no placeholder, so the alternate hint was verified only in replay. Pointing to Reload on Google took 47 ms and clicking it took 399 ms, including control and screen checks.

**Build 11** was the first run before the change to placeholder handling.

| Site and query | Submitted | Confirmed from start |
| --- | ---: | ---: |
| YouTube · openai skydive demo | 373 ms | 456 ms |
| YouTube · how rainbows form | 248 ms | 991 ms |
| Amazon UK · noise cancelling headphones | 305 ms | 705 ms |
| Amazon UK · wireless earbuds | 214 ms | 1,571 ms |

Each second query replaced the first in the same tab. On the empty Google homepage, pointing to Reload took 57 ms and clicking it took 331 ms, including the target and screen checks.

On Google, the homepage field was named “Search” with an “Ask anything” hint. Build 11 refused it. Direct typing worked in 153 ms. A separate named click could not find the Google Search button, so the first query was submitted manually. Glide replaced the query on the results page and sent “why is the sky blue” in 259 ms. Google showed a CAPTCHA with that exact query. Glide paused without retrying. See the [steps to repeat the search test](#private-chrome-checks).

## Glide 0.6.1 on Mac

Build 10 passed 559 offline checks on the Apple silicon development Mac. The notch shows a one-line preview while the planner works. Glide checks the results of a website search before it moves on.

| Check | Result |
| --- | --- |
| Notch | Idle measured 146 × 36 points, listening 192 × 36, and a long preview 309 × 36. |
| Corrections | A simulated change of instruction stopped a three-step task during the second step. The next turn received the first completed action and a warning about the step in progress. Only the replacement ran next. |
| Focus and typing | In a separate replay with intercepted key events, all six temporary focus gaps recovered with one submission per query. Stable single-line and multiline search fields each submitted once. Eight unsafe or unresolved cases sent no Return, including a field that changed to a message box. |
| Finding the field | A simulated browser exposed a toolbar and web controls. Four supported searches reached the next step. Eleven cases stopped before typing, including ambiguous fields, a message box, a secure field, a different site and an overlay. |
| Results | The replay checked both field types, ignored Return, different results and a change of window, each with and without a follow-up. Only matching results allowed the next step. |
| Mac download | Unpacked the ZIP, verified its checksum and local signature, and checked both architectures in the app and expiry helper. The Apple silicon build was launched. Intel hardware and public download acceptance remain untested. |
| Source installer | Installed under a temporary home folder with a space in its path. The next installation stopped and the app checksum stayed the same. |

The replay used a simulated page and intercepted input. It did not recognize speech or measure how long real websites take to load.

### Private Chrome checks

These checks used Local commands in a private Chrome window. Times start when Glide executes a step and exclude speech recognition and model planning. A matching title and address can arrive before the entire page has loaded.

| Build 9 | What happened |
| --- | --- |
| Amazon UK | The field, heading and window title matched both searches. The follow-up replaced “noise cancelling headphones” with “wireless earbuds” and submitted in 257 ms. Confirmation took another 1,664 ms. |
| YouTube | A search for “openai skydive demo” returned videos about Skydive. Glide confirmed the results in 915 ms total. Outside input cancelled a follow-up before submission and the first query stayed intact. |
| Google | Chrome exposed the search box as a multiline text area. Typing worked, but the search command skipped the box on both the home and results pages. This prompted the multiline change in build 10. |

To repeat the search check without an API key, open a private Chrome window on the main display and visit a search site. Keep Chrome in front. In Glide, choose **… → Local commands**.

1. Run `search how rainbows form`. Compare the field, title and visible results.
2. In the same tab, run `search why is the sky blue`. Check that the first query was replaced and the results changed.
3. Click **Stop**. If Glide paused, record whether the text, the results or only the confirmation was missing. Use public test terms since each search goes to the website.

## Glide 0.6.0 on Mac

The local build passed 519 offline checks on Apple silicon. Some checks depend on which apps are installed. A separate input test used temporary Mac fields and a fresh, signed-out Chrome profile.

| Check | Result |
| --- | --- |
| First launch | The installed app showed three missing permissions after a local signature change. Closing Setup showed the idle notch. Its menu reopened Setup without starting the microphone. |
| Notch | 146 × 36 points idle and 192 × 36 listening. Setup and text entry expand only when needed. |
| Typing | Ten fields across AppKit, WebKit and Chrome received the exact same sample, including Hindi and emoji. Two password fields blocked input. |
| Website search | Three queries each on YouTube and Amazon UK led to six matching results-page titles. Four follow-up searches replaced the previous query and submitted in 194–240 ms each in one run. |
| Keychain | A disposable test value saved, updated, reloaded in a second process and was removed. |
| Installer | A clean build installed with `--no-open` under a temporary home path containing spaces. The signature verified. Reinstalling stopped and left the original executable’s checksum unchanged. |

The first query per site used a simulated plan with the page already open. The four follow-ups used Local commands. Submission times exclude speech, model planning and results loading. The test exercised real controls on both websites. It did not measure live voice recognition or guarantee that every website exposes an accessible search box.

## Glide 0.5.0 on Mac

| Check | Result |
| --- | --- |
| Local build on Apple silicon | 484 offline checks passed with Xcode 27. |
| [GitHub on Apple silicon](https://github.com/apoorvgarg31/glide/actions/runs/49912311106) | 482 offline checks passed. The app built, installed and passed signature verification. |
| [GitHub on Intel](https://github.com/apoorvgarg31/glide/actions/runs/49917014639) | 482 offline checks passed. The setup script built and verified the app in a temporary home folder with spaces. A second install stopped and the original executable retained its checksum. |
| [Public setup ZIP](https://github.com/apoorvgarg31/glide/releases/tag/v0.5.0) | The download matched the published SHA-256 checksum. The installer ran with `--no-open` in a clean test folder on Apple silicon. The test covered the build and signature, leaving Finder's first-open prompts untested. |

The [app registration checks](../Tests/Conversation.swift) depend on installed apps. The local Mac also had Outlook and ChatGPT. None of the offline checks needs an API key.

### What the demo shows

The [12-second demo](https://cdn.jsdelivr.net/gh/apoorvgarg31/glide@main/Examples/Glide-Demo.mp4) uses Glide’s [Text panel](../Sources/Controller.swift), [plan handling](../Sources/Pilot.swift) and [drawing layer](../Sources/Canvas.swift) over the included illustration. Three sample model replies drive the drawing, diagram and follow-up. The clip uses no live microphone, API call or desktop recording. Its timing is for playback. For measurements from a real model session, see [Live Text session on 0.5.0](#live-text-session-on-050).

## Earlier versions

[0.4 overlay](Glide-Overlay.png) · [Artwork](Ocean-Beach.png) · [Public source video at 4h 52m 16s](https://www.youtube.com/watch?v=-NYwPngJBi8&t=17536s)

## What happened on the Mac

| Test | Observed result |
| --- | --- |
| 0.3.1 · live Text conversation | Opened Calculator and Safari. The immediate new tab stopped at the browser’s missing focus check. The new tab worked separately. |
| 0.3.1 · video selection | Glide opened the YouTube homepage and declined the full video link. The operator opened the exact public link in Safari, selected a frame in the Ocean Beach chapter and paused playback. |
| 0.3.1 · live visual question | Glide identified the turquoise palm-print shirt, palm trees and pink roof correctly. It said it could not annotate the video. |
| Image handoff | The desktop ChatGPT app was unavailable to Computer Use. The built-in image tool generated the illustration from the video-only frame. Glide did not upload it to a desktop chat. |
| 0.4.0 · installation | Code signature verified. The running app confirmed Microphone, Accessibility and Screen Recording access. |
| 0.4.0 · local camera | The installed process logged one completed check. The panel reported that the camera had stopped. The overlay cleared after one minute. No photo or scene labels are in this report. |
| 0.4.0 · native writing | The idle Preview overlay control showed an active guide and Clear control. The local renderer was checked separately with the two notes, circle and arrow pictured above. Those annotations are test data. |
| 0.4.0 · local execution | Opened Calculator. Panel time was 181 ms. The system log measured 182 ms. The test ended with screen sharing off. |

## Live Text session on 0.4.0

The installed app ran ten typed requests from 01:53 to 01:59 IST. Nine completed. The microphone stayed off for these requests. Timings came from local phase logs and the panel. No transcript was enabled for this run.

| Request | What we could verify |
| --- | --- |
| Open Calculator, Safari, then a new tab | All three completed in order. The new tab took 987 ms including the wait for focus. |
| Two notes and an arrow | All three operations completed. |
| Open the exact public video link | Safari reached the specified video at 4:52:16. |
| Draw an IT diagram, then try a simpler one later | Glide completed three notes and five marks in 22 ms after a 2,629 ms plan. The second request used three notes and two arrows after clearing. The events confirm drawing calls, not the placement of individual labels. |
| Inspect the video and annotate it | The visual response took 2,684 ms. The planner also added two notes and a mark without seeing the image itself. Their accuracy was not verified. |
| Describe the paused scene | The answer correctly described the shirt, palms and roof. First visible words took 1,069 ms, the plan took 2,084 ms and the vision response took another 4,398 ms. |
| Hold a screenshot | The panel showed a local preview after an 81 ms capture. It was cleared without dragging or sharing. |
| Check London weather twice | The first attempt produced no verified answer. The second specified [a source](https://www.timeanddate.com/weather/uk/london) and returned the reported Northolt observation for 19:20 GMT on 16 December. No cause was established for the first failure. |

Across the ten requests, median times from requesting a response were 374 ms for acknowledgement, 811 ms for the first words and 1,828 ms for a complete plan. These times overlap. Vision or search, when needed, came afterwards. This is a small mixed sample from one session.

## Where the time went

The prior voice session used GPT-Realtime-2.1 at low reasoning effort. These are post-request timings. They exclude the speaker’s utterance and turn detection.

| Voice event | Samples | Median |
| --- | ---: | ---: |
| Realtime response created | 13 | 276 ms |
| Complete validated plan | 9 | 1,260 ms |
| Created to plan, paired within the same turn | 9 | 912 ms |
| Native opening step | 6 | 70 ms |
| Image preparation | 4 | 81.5 ms |
| One vision response | 4 | 3,847.5 ms |

The stages overlap. The first two medians are measured from the same starting point. In the separate live typed video test, the three consecutive stages took 2,046 ms to plan, 40 ms to prepare the image and 5,104 ms for the visual response. Two prior interactive tasks requested another screenshot before proposing a click. Version 0.4 gives read-only questions a separate single-image request. Interactive work can still require more than one response.

The Mac interface reported layout and state-update warnings during mode changes and text entry. The installed Local command completed. This run did not establish any connection between those warnings and model response time.

## Glide 0.5 visual checks

[Motion preview](Glide-in-Motion.mp4) · [Notes and ink](Glide-Notes.png) · [Diagram](Glide-Diagram.png)

These examples use sample text and the public-scene illustration. They were rendered locally with SwiftUI. The clip samples the writing and drawing animations with extra time for reading between the two requests. It contains no screen recording, voice input or model calls.

The reference was the infrastructure diagram visible in the Skydive Mac app. Its labels, thin outlines and branched arrows were visible together. No separate typed text request was sent to Skydive. Glide uses its own drawing code.

The locally signed 0.5 build and its bundled trace helper passed signature verification. All 476 offline assertions passed. The checks exercise the new planner format with a simulated reply. They cover a chain, branching trees, rejected parent references, label limits, changing the available space, reducing overlap with the drawing and clearing the result. The strokes and lettering were also checked on a white background and on the illustrated rooftop.

## Glide 0.5 installation

The installed 0.5.0 app and its trace helper passed signature verification. macOS rejected all three earlier permissions because the new build had a different local signature. Only Glide’s Microphone, Accessibility and Screen Recording entries were restored. After relaunch and the user’s Microphone approval, Glide reported all three as allowed. Trace was off. No voice session or camera test ran as part of this installation.

## Live Text session on 0.5.0

Glide completed four drawing and writing requests between 02:40 and 02:48 IST. A separate request activated Preview. The [visual recap](Glide-Text-Check.png) recreates the three visually checked results with Glide’s SwiftUI views. It preserves the wording and approximates placement on clean backgrounds. The temporary desktop screenshots were discarded.

| Request | First words in panel | Complete plan | Mac steps | Result |
| --- | ---: | ---: | ---: | --- |
| Two notes | 1,028 ms | 1,769 ms | 139 ms | Both headings and sentences matched exactly. The mint and peach headings separated the two notes. |
| Three marks | 767 ms | 1,577 ms | 16 ms | The log confirmed three drawing steps. This first sketch was not visually checked. |
| IT infrastructure | 1,458 ms | 2,513 ms | 39 ms | All five labels fit. Browser → Load Balancer → App Server split correctly into Cache and Database. Some background text showed through on the right. |
| Caption and three marks | 765 ms | 1,808 ms | 66 ms | “Right here” and “This is the spot.” stayed clear of the drawing. The curved arrow pointed into the central shape and the rounded box sat at lower right. The requested circle looked oval. |

The first two timing columns share a starting point. Mac steps are the sum of logged action times after planning and exclude the rest of the drawing animation. Each row represents one request.

A separate check of [the renderer](../Sources/Canvas.swift) reproduced the oval. A shape spanning 30% of both axes measured 399 × 259.2 points on a 1,330 × 864 canvas and 300 × 300 points on a square canvas. The exact live coordinates were not recorded. On a smaller 556 × 354 test canvas, automatic placement also let the caption cover part of the arrow. On the live Mac display the caption was clear of it.

Glide ran in Text mode with tracing off. No microphone, camera or vision request ran. Clear removed the diagram. Stop ended the session and cleared the remaining marks. Glide was left idle with Voice selected.

## How to repeat the checks

The 0.4 release passed 396 offline assertions. The suite covers the complete-plan gate, stale streamed events, focus retry and rejection, typed link restrictions, overlay geometry, cancellation, simulated private camera results and web citation validation. The speech harness synthesized and discarded three 24 kHz clips without opening the microphone.

See [the guide](../docs/guide.md#repeatable-speech-comparison) for a separate opt-in comparison using identical audio. Preview timing, end-to-end action timing and correctness should be compared separately. The faster model has no measured advantage in this run because no live model comparison was made.
