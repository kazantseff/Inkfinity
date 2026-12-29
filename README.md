# Inkfinity

An iPhone reader built in SwiftUI for iOS 26 and later. Native Liquid Glass controls sit over full-bleed cover art. Choose vertical scrolling or right-to-left pages, bookmark titles, and resume reading on the same device.

## Reading

Search MangaDex in Russian or English. The bundled discovery shelf is a snapshot of Russian-language releases. Open a title to fetch its current chapter list. A search result may have no accessible chapters. The reader credits translation groups alongside each chapter. Files saved with the download control are available under Library → Downloads.

Paste a public MangaBuff or MangaPoisk title or chapter URL in Search to open that edition. These integrations only read publicly linked pages. Some title pages list a subset of chapters. Use a direct chapter URL for missing entries. Site changes can affect compatibility. Additional services open in your browser. The short, AI-illustrated sample is bundled for offline testing.

Inkfinity is independent of the listed services. Read only material you are entitled to access. The app has no ads, subscription or account. It requests remote covers, catalog records and chapters from the relevant services. Reading history stays on the device. MangaDex image requests report delivery statistics as described in the [MangaDex API documentation](https://api.mangadex.org/docs/04-chapter/retrieving-chapter/). Credit goes to [MangaDex](https://mangadex.org/) and the groups listed in the reader. Group leads can request removal through a repository issue with the series, chapter and group details.

## Installing a release

In AltStore Classic, open **Sources**, tap **+** and paste the following address. Add Inkfinity, then tap **Get**.

https://raw.githubusercontent.com/kazantseff/Inkfinity/main/altstore.json

For manual installation, use AltStore Classic on an iPhone running iOS 26 or newer. Download the unsigned IPA from Releases to Files. Open AltStore, select My Apps, tap + and choose the IPA. AltStore signs the app using your Apple account. Keep AltServer available on the same local network or connect by USB. Free accounts require refreshing within seven days.

## Building

Use Xcode 26 or newer with an iOS 26+ simulator and XcodeGen. Run `xcodegen generate` from the repository root to open the generated project in Xcode. Run `bash Scripts/ios.sh` to build an unsigned device IPA and run the test target, or use the manual GitHub Actions workflow. No signing certificates are stored in this repository.

The device artifact is written to `outputs/Inkfinity-unsigned.ipa`. To refresh the discovery shelf, run `python Scripts/catalog.py` with requests installed. The script updates metadata only.
