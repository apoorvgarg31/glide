# Security policy

## Report privately

Use [Report a vulnerability](https://github.com/apoorvgarg31/glide/security/advisories/new) for unintended desktop access, disclosure of private data, or an action that ran without the expected confirmation. Keep these details out of public issues and pull requests.

Include your Glide version, macOS version, mode and a minimal example using fictional data. Explain what you expected, what occurred and whether the action could be stopped. Leave out keys, real account data, desktop screenshots, session traces and recordings.

The maintainer reviews reports for the latest release and the current `main` branch. Older builds may require an update. Please coordinate any disclosure through the private report.

## Use Glide safely

- Try **… → Preview overlay** while idle. Grant Accessibility and Screen Recording only to the copy you intend to use. Voice also requires Microphone. Camera is optional.
- Use a private workspace. Visual requests can send the main display to OpenAI. Nearby voices can trigger actions while Voice is active.
- Glide clicks and types automatically by default. On a shared Mac, enable **… → Controls → Review clicks and typing** and keep voice confirmation off. Check proposed actions before confirming. Press Escape twice or click **Stop** to end the session.
- The secure field keeps your key in memory until quit. **Save to Keychain** stores it on this Mac. Remove it with **… → Setup → Forget**. If you use file-based configuration, keep the file private and outside version control. Never attach it to a report.
- Glide does not record session traces. Files saved by earlier versions retain their original expiry time. A website can see the search text you enter there.

See the [guide](docs/guide.md#limits-and-privacy) for what Glide sends and stores.
