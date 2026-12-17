# Contributing to Glide

A good first contribution can be a clearer setup step, a small layout fix, or a test that captures a confusing interaction. [Open an issue](https://github.com/apoorvgarg31/glide/issues/new/choose) to discuss a change that affects consent, model costs or the way Glide responds to commands.

## Run your copy

1. [Fork Glide](https://github.com/apoorvgarg31/glide/fork) and clone your fork. Open the project folder in Terminal.
2. Use Xcode 26 or newer. Create a branch with `git switch -c your-change`.
3. Run `make test` for offline tests. Use `make run` to try the panel. Quit any installed copy first so you know which build you're testing.

The tests simulate network replies and input. They need no API key. The [optional speech comparison](docs/guide.md#repeatable-speech-comparison) makes paid requests only when you explicitly opt in. Never add a personal key to a workflow.

## Where to start

| For changes to | Look at | Test with |
| --- | --- | --- |
| Understanding a request and its follow-ups | [Plan](Sources/Plan.swift), [Realtime](Sources/Realtime.swift) | [Conversation](Tests/Conversation.swift) |
| The panel and drawings | [Controller](Sources/Controller.swift), [Canvas](Sources/Canvas.swift), [Diagram](Sources/Diagram.swift) | [Annotations](Tests/Annotations.swift) |
| Desktop actions and stopping | [Pilot](Sources/Pilot.swift), [Desktop](Sources/Desktop.swift) | [Offline](Tests/Offline.swift) |
| Local credentials and legacy file expiry | [Keychain](Sources/Keychain.swift), [TraceFiles](Sources/TraceFiles.swift) | [Trace](Tests/Trace.swift) |

## Send a pull request

- Keep each change focused. Add an offline test for changed behavior and describe what you verified on a Mac.
- For visual changes, use invented content or the included illustration. Keep real screens, logs, session traces, API keys and audio out of commits and attachments.
- Preserve the user's ability to cancel and review actions. Explain any new permission, network request or stored data.
- Run `make test`, `make app` and `git diff --check`. Push your branch to your fork and open a pull request against `main`. A maintainer may need to approve the workflow before it runs.
- Address review conversations and let the macOS checks finish. Changes merge through a squash commit.

Contributions are offered under the project's [MIT license](LICENSE). Please follow the [code of conduct](CODE_OF_CONDUCT.md). Report security concerns [privately](SECURITY.md).
