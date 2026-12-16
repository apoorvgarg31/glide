# Security policy

## Report privately

Use [Report a vulnerability](https://github.com/apoorvgarg31/glide/security/advisories/new) for unintended desktop access, disclosure of private data, or an action that ran without the expected confirmation. Keep these details out of public issues and pull requests.

Include your Glide version, macOS version, mode and a minimal example using fictional data. Explain what you expected, what occurred and whether the action could be stopped. Leave out keys, real account data, desktop screenshots, session traces and recordings.

The maintainer reviews reports for the latest release and the current `main` branch. Older builds may require an update. Please coordinate any disclosure through the private report.

## Use Glide safely

- Start with **Preview overlay**. Grant Accessibility and Screen Recording only to the copy you intend to use. Voice also requires Microphone. Camera is optional.
- Use a private workspace. Visual requests can send the main display to OpenAI. Nearby voices can trigger actions while Voice is active.
- Read proposed actions before confirming them. Keep voice confirmation off on a shared Mac. Press Escape twice or click **Stop** to end the session.
- Keep your API key in the secure field. If you use file-based configuration, keep the file private and outside version control. Never attach it to a report.
- An optional trace may contain sensitive text. Leave tracing off unless needed, and delete a trace early from the panel if appropriate.

See the [guide](docs/guide.md#limits-and-privacy) for what Glide sends and stores.
