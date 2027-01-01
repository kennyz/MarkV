# MarkV Privacy Policy

Effective date: December 31, 2026

This policy applies to the MarkV macOS app, including MarkV - Markdown Editor on the Mac App Store. MarkV is a local-first Markdown editor maintained by the MarkV project.

Version 1.8.0 and later do not include AI editing. If you use an earlier version from GitHub, see [AI editing in earlier versions](#ai-editing-in-earlier-versions).

The Mac App Store edition does not provide GitHub version checks; it receives updates through Apple's App Store. The version checks described below apply only to the separately distributed GitHub edition.

## Local documents and settings

Core editing does not require an account. Documents and imported local images are stored in locations you choose on your Mac. Folder browsing, document search, and PDF export are performed locally. MarkV does not operate a document storage or synchronization server. Files in a folder you synchronize with another service remain subject to that service's policies.

Preferences, recent-file references, and access bookmarks are stored locally. Search indexes stay in memory.

## Network connections

Version checks contact GitHub to retrieve the latest public release information. These requests do not include your documents or search queries. GitHub can receive ordinary connection information, such as your IP address and the update checker's user-agent.

Documents containing remote image URLs can cause WebKit to request those images from their hosts. Those hosts can receive the image URL and ordinary network information. Opening an external link uses your browser or the relevant system application and is governed by that destination's policies. Use local images when you do not want remote image requests.

## Analytics, advertising, and tracking

MarkV contains no advertising or analytics SDK and does not use data for cross-app tracking. The MarkV project does not sell document content or maintain a server-side profile of your editing activity. Third-party services you choose to use have their own practices, as described above.

## AI editing in earlier versions

This section applies only to GitHub editions of MarkV earlier than 1.8.0 that include AI editing. The Mac App Store edition has never provided it.

In those versions, AI editing is disabled by default. If you enable it and configure an OpenAI-compatible service, MarkV sends the selected text and editing instruction, or the prompt you entered, to the endpoint you configured when you invoke an AI action. Requests also include the model name and, when supplied, your API key for authentication. MarkV does not automatically upload your folder or other documents as context.

The AI provider receives the request directly; the MarkV project does not proxy it. The provider may receive network information such as your IP address and may retain or use requests according to its own privacy policy and your account settings. MarkV cannot control a provider's retention, training, or deletion practices. Deletion of information already held by a provider must be requested from that provider.

The API key is stored in macOS Keychain. Version 1.8.0 and later neither read nor delete a key saved by an earlier version. To remove it, clear the key in Settings before you update, or delete the `io.markv.app.ai` item in Keychain Access.

## Support and your choices

Support is available through [GitHub Issues](https://github.com/kennyz/MarkV/issues). Information you voluntarily post there is visible according to GitHub's settings and policies. Do not post API keys, private documents, or other sensitive information in a public issue. The project uses information you submit to respond to support requests and investigate reported problems.

You control your local documents and can delete them using macOS. Removing the app does not necessarily remove documents, preferences, Keychain entries, or copies held by backup or synchronization services. Requests to remove information in third-party services should be directed to those services.

## Changes and contact

This policy may be updated when MarkV's behavior changes. The current version and its effective date will be published in this repository. For privacy questions, contact the maintainer through [GitHub Issues](https://github.com/kennyz/MarkV/issues) without including sensitive information.
