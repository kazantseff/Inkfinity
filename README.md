# Inkfinity

An iPhone reader built in SwiftUI for iOS 26 and later. Native Liquid Glass controls sit over full-bleed cover art. Scroll vertically through every chapter, bookmark titles, and resume reading on the same device.

## Reading

Open **Discover** to browse the live MangaDex catalog. **See all** on a Home category opens Discover with Manga or Manhwa selected. Combine genres, filter by title and publication status, or sort by popularity, rating, latest chapter, year or title. Selected genres must all match. More covers load as you scroll. MangaDex limits each query to 10,000 results, so narrow broad searches to reach more titles. Matches reflect the catalog index. Opening a title checks the chapters currently available in your language.

Choose RU or EN on Home, Picks or Search to switch the interface, title details and chapter requests together. The bundled shelf includes Russian translations. Live titles use the available source text when a translation is missing. External editions retain their own chapter language. The bundled discovery shelf is a snapshot of Russian-language releases. Open a title to fetch its current chapter list. A search result may have no accessible chapters. The reader credits translation groups alongside each chapter. Files saved with the download control are available under Library → Downloads.

When MangaDex offers several Russian aliases, Inkfinity prefers one that starts with the complete Russian name of a related series. An explicit primary Russian title takes priority. If there is no match, catalog order is preserved. Search and Discover refresh names in saved titles, history and downloads when those titles appear again.

If MangaDex has no hosted chapters, Inkfinity automatically checks public editions in the selected language. It sends the title or its alias to MangaPoisk and MangaBuff for Russian or MangaRead for English. When Russian translations differ, Inkfinity can check the English title on up to two MangaPoisk results per query against the catalog names. Only a matching name with a readable first listed image qualifies. No provider account, external app or paid chapter flow is used. Catalog searches with a title also include works without a MangaDex translation. Discover keeps its language filter.

Chapter credits identify the source. Inkfinity loads every page of MangaPoisk’s public Chapters tab for both catalog matches and pasted links. Large lists can take a few seconds. Retry if a page fails to load. Providers may still have gaps. The reader can follow linked next chapters, or you can paste a public title or chapter URL from a supported provider into Search. Availability varies by title, region and provider.

### Download a title

Open a manga or manhwa and tap **Download All** (**Скачать всё**) below Read now or Resume. Confirm the number of remaining chapters and source. Inkfinity saves the listed chapters of that edition in reading order, including distinct translations. MangaDex also supports individual downloads. MangaBuff chapters require a working offline option from the provider. Use only material and download methods you have permission to use. [MangaPoisk requires prior authorization for automation](https://mangapoisk.dev/legal).

Keep Inkfinity open and use Wi-Fi for large titles. Follow progress or cancel on the title or in **Library → Downloads**. Completed chapters stay on this iPhone. After cancellation or interruption, tap Download All again to fetch only missing chapters. Unavailable chapters can leave gaps. Open a saved chapter in Downloads to read offline and move between saved chapters of that edition.

Inkfinity is independent of the listed services. Read only material you are entitled to access. Reading requires no Inkfinity account. It requests remote covers, catalog records and chapters from the relevant services. Reading history stays on the device unless you opt to include it in a ChatGPT request. MangaDex image requests report delivery statistics as described in the [MangaDex API documentation](https://api.mangadex.org/docs/04-chapter/retrieving-chapter/). Credit goes to [MangaDex](https://mangadex.org/) and the groups listed in the reader. Group leads can request removal through a repository issue with the series, chapter and group details.

## ChatGPT recommendations

Open **Picks** and choose **Continue with ChatGPT** to authorize [ChatGPT plan usage](https://developers.openai.com/siwc/token-sharing-open-source). This is optional and uses your allowance or credits. Sign-in runs in Safari with a temporary loopback callback. Credentials stay in the iPhone Keychain. Use the gear to refresh available models or sign out.

If sign-in fails while reading a response, the app shows a short code such as `identity.aud` or `exchange.expires_in`. Report only that code. Keep sign-in URLs, account details and tokens private. If the model list fails after sign-in, use **Refresh models** in ChatGPT settings.

Choose a category and describe what you want. **Preview data for ChatGPT** shows the prompt, language, taste notes, votes, recent prompts and discussion that will go to OpenAI. Sharing up to 80 recent titles with genres and chapter numbers and 100 saved titles is off by default. Page images, paths, source URLs and download records are excluded. The profile, votes and five recent successful lists are local to the app and shared across sign-ins. Follow-up discussion is temporary.

Inkfinity searches MangaDex for suggested names, including alternative titles, and checks for chapters in your selected language using the same fallback as the reader. Only confirmed new matches appear, so there may be fewer than five. Availability can change. Open a cover to read, bookmark to save to Library, vote to adjust later recommendations or ask about a numbered result. No automatic repeat generation occurs. Tap Done or drag the page to dismiss the keyboard without submitting. Sending a request dismisses it and the view scrolls to the reply.

## Installing a release

In AltStore Classic, open **Sources**, tap **+** and paste the following address. Add Inkfinity, then tap **Get**.

https://raw.githubusercontent.com/kazantseff/Inkfinity/main/altstore.json

For manual installation, use AltStore Classic on an iPhone running iOS 26 or newer. Download the unsigned IPA from Releases to Files. Open AltStore, select My Apps, tap + and choose the IPA. AltStore signs the app using your Apple account. Keep AltServer available on the same local network or connect by USB. Free accounts require refreshing within seven days.

## Building

Use Xcode 26 or newer with an iOS 26+ simulator and XcodeGen. Run `xcodegen generate` from the repository root to open the generated project in Xcode. Run `bash Scripts/ios.sh` to build an unsigned device IPA and run the test target, or use the manual GitHub Actions workflow. No signing certificates are stored in this repository.

The device artifact is written to `outputs/Inkfinity-unsigned.ipa`. To refresh the discovery shelf, run `python Scripts/catalog.py` with requests installed. The script updates metadata only.
