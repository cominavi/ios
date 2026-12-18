# Profile v2

Design for the Profile tab of ComiNavi iOS (iPhone and iPad, iOS 18+, Liquid Glass on iOS 26 and later): the Profile root, Account with the name and photo, the photo crop, Find Circles from X, notifications (inbox and settings), the Circle.ms link and favorites copy, Comiket Tools (the former Toolbox), Storage, and the attention and deletion flows. It replaces `ComiNavi/Screens/ProfileScreen.swift`, `ProfileEditorScreen.swift`, `ImageCacheManagementScreen.swift`, `ComiNavi/Views/FollowingImportView.swift`, `FollowingImportModel` (replaced by `XCircleSearch`) and the Toolbox hub view. It keeps `CominaviProfileStore` (with the pending-change rules in §4.3), `FollowingImportAPI`, `FollowingCircleMatcher`, the Toolbox stores, the favorites PDF renderer and every authentication rule in `/Users/galvin/repos/cominavi/AGENTS.md`. The code lives in `ComiNavi/Features/Profile`, `ComiNavi/Features/FollowingImport` and `ComiNavi/Features/Toolbox`.

Pictures of the key screens: the overhaul mockups, screens 12–17. Sample person: Mika (display name "Mika"), signed in with Circle.ms, Apple also linked, C104 catalog open.

References: `audit` = the overhaul's Profile audit (problem IDs such as B1, E3, F1); `dx` = the dxrating iOS design system (`docs/design-system.md` in dxrating-ios); `AGENTS` = the product rules in the cominavi repository's `AGENTS.md`; `shared plans` = the Shared Plans v2 design.

---

## 1. Principles

1. **Settings are the real system list** (dx Rule 3). Every settings screen is an inset-grouped `List` with `Section` headers and footers, `NavigationLink` for chevrons, `LabeledContent` for trailing values, `Toggle` for switches, `Picker(.menu)` for a choice of values, `Link` for web pages. Nothing hand-draws a row, a separator or a chevron. A page whose job is to explain a feature and report whether it works, Copy Favorites to Circle.ms (§4.8), is not a settings list: it is built from the design system's cards and buttons, as Apple's own feature pages are (decision 59). A task that is read and decided rather than set, Delete Account (§4.6), is a designed page too: a list of plain rows there read as settings to tap (decision 74).
2. **One row look on the root.** Every Profile root row has a leading icon plate (§2) so separators start under the title. Pages below the root use plain system rows without plates, as Settings' detail pages do. Destructive rows are red text with no icon, alone in their section. Accent colour appears only on toggles and in the one primary button of a flow.
3. **A row that is off says why in its section footer.** A disabled row greys its own subtitle, so the reason goes where it stays readable. A row is turned off only for a fact that is known (signed out, no catalog open). When a state could not be read (the server is unreachable), the row stays on and the tap reports what happened where it happened.
4. **Pushes are places, sheets are tasks.** Account, Inbox, Notification Settings, Circle.ms, Find Circles from X, Comiket Tools pages, Storage and the attention page are pushes. Sign in, the photo crop, Report a Problem and Delete Account are sheets or covers. Nothing in Profile asks with a system alert or confirmation dialog: a small destructive step asks in place (§1.7), Sign Out asks in a small sheet (§4.5), deleting the account is confirmed by holding its control on its own page (§4.6), and clearing the X results is undone rather than asked (§4.9.4). Name and photo are edited in place on Account.
5. **Profile owns** account identity, name and photo, the notification inbox and settings, the Circle.ms link and favorites copy, and the Comiket Tools entry points (AGENTS "iOS navigation"), which include the favorites tools Printable Map and Color Labels.
6. **Sync internals never reach the main list.** Unsent changes and rejected favorite writes become one "Needs Your Attention" row with plain words.
7. **A destructive step asks in place.** Remove Photo, Discard Change, Discard Changes, Remove Catalog and Clear Images replace the control that asked with an `InlineConfirmation` (design system): a `.headline` question, one `.subheadline` secondary sentence that says what happens, and **Cancel** (`.insetAction`) beside the action (`.destructiveAction`) in an `AdaptiveButtonRow`, Cancel leading as in an alert. The swap cross-fades in 0.2 s (none with Reduce Motion), and VoiceOver moves to the question. Cancel brings the control back where it was.

## 2. Row anatomy

- **Icon plate** (Profile root only): 28 × 28 pt, continuous radius 7, fill `Color(.secondarySystemFill)`, the glyph fitted into a centred box of 58 % of the plate (16 pt on a 28 pt plate), `.medium`, in `.primary`. A box, not a font size, so a wide symbol (`tray`, `person.2`) keeps the same even inset as a tall one (`bell`); at a 15 pt font size the wide ones ran almost edge to edge (owner feedback 2026-12-18, W8.7). Scales with Dynamic Type up to 40 pt (`@ScaledMetric`, capped). The plate is a `Label`'s icon, so the system aligns separators to the title. Glyphs are SF Symbols, which follow Dynamic Type weight and Bold Text; if the owner keeps Lucide app-wide (architecture.md §7 item 1), `LucideIcon` maps each name at the cost of those behaviours.
- **Title** `.body`; **subtitle** `.footnote` `.secondary`, up to 2 lines; **trailing value** through `LabeledContent`, counts included (the Inbox's unread count reads like a Mail mailbox count, before the chevron). At accessibility sizes the plate takes its own line above the title, as in Settings, and the title and subtitle run the full width with no line limit. The Privacy Policy row keeps its external arrow at the trailing edge, where the other rows have their chevron.
- Minimum row height 44 pt; system insets; no added padding inside rows.
- **Failures** are said in the app's own words (`ProfileFailure`): "You're offline. Connect to the internet and try again." when offline, an app-written reason when there is one, otherwise what did not happen ("You weren't signed out. Try again." / 「ログアウトできませんでした。もう一度お試しください。」). A server's message or the system's text for an unexpected error never reaches a page.
- **Parts in a line** are joined with the language's separator, " · ", 「・」 in Japanese (`ProfileFormatting.joined`). Where the parts may not fit one line (an X match's place and handles, the root's section headers "Favorites · C104" and "Comiket Tools · C104"), they go one per line instead (`ProfileSeparatedText`), so no line ends in a separator. A root row's status ("12 found · Yesterday") follows the rows' rule instead: one line below the accessibility sizes, a line per part at them. Dates read "Today 14:02", "Yesterday 09:10", then "Aug 2 14:02"; a line too short for the time keeps the same day words.
- Sub-screens use `.listSectionSpacing(.compact)` and `ReadableWidth` 560 on iPad.

---

## 3. Information architecture

```
Profile (tab root, large title "Profile" / 「プロフィール」)
├─ push   Account (name and photo in place)                  §4.2, §4.3
│   ├─ cover  Move and Scale (crop)                           §4.4
│   ├─ sheet  Sign Out (sized to its content)                 §4.5
│   └─ sheet  Delete Account                                  §4.6
├─ push   Needs Your Attention (only when something does)     §4.14
├─ push   Inbox                                               §4.7.1
├─ push   Notification Settings                               §4.7.2
├─ push   Copy Favorites to Circle.ms                         §4.8
├─ push   Find Circles from X                                 §4.9
├─ push   Day-of Checklist / Getting to Big Sight / Official Links / Notices   §4.11
├─ push   Printable Map / Color Labels                       §4.10
├─ push   Storage                                             §4.12
├─ sheet  Report a Problem                                    §4.13
├─ link   Privacy Policy (Safari)                             §4.13
└─ push   Licenses                                            §4.13
Other tabs' "Sign In" → presents the sign-in sheet directly (not a tab switch); every route uses one sheet, closed by the round "x" at the top trailing edge ("Cancel" before iOS 26)
Tab item: the person's photo or monogram, or the app's person glyph when signed out; the picture is decorative, so VoiceOver reads the tab as "Profile"; `.badge(n)` = the items in Needs Your Attention (§4.14), so the badge and the root's attention row always agree
Plan events badge the Shared Plans tab (shared plans §4.1), not Profile.
```

---

## 4. Screens

Measurements for iPhone 17 Pro (402 × 874 pt) at the default text size; also checked at 375 pt in English and Japanese.

### 4.1 Profile root

`List`, inset grouped, large title "Profile" / 「プロフィール」, `.refreshable` (reloads the profile, the inbox count and Circle.ms status).

#### 4.1.1 Signed in

| # | Section header | Row | Icon | Trailing | Tap |
|---|---|---|---|---|---|
| 1 | — | **Account row** (§4.1.3) | 60 pt avatar | chevron | push Account |
| 2 | — | "2 Things Need Your Attention" / 「対応が必要な項目が2件」 (only when any) | `exclamationmark.triangle.fill` (orange glyph on the plate) | chevron | push §4.14 |
| 3 | Notifications / 通知 | Inbox / 受信箱 | `tray` | "3", the unread groups (none when all are read) | push §4.7.1 |
| | | Notification Settings / 通知設定 | `bell` | "On" / 「オン」, "Off" / 「オフ」 | push §4.7.2 |
| 4 | Favorites · C104 / お気に入り・C104 | Copy Favorites to Circle.ms / お気に入りをCircle.msにコピー | `arrow.triangle.2.circlepath` | subtitle: "On" / 「オン」, "Off" / 「オフ」, "Not linked" / 「未連携」, "Needs sign-in again" / 「再ログインが必要」 | push §4.8 |
| | | Find Circles from X / Xのフォローからサークルを探す | `person.2` | subtitle: "18 found · Yesterday" / 「18件・昨日」 after a search, the day written as on the X page ("Today", "Yesterday", then "Aug 2"); "Searching… 1,240" / 「検索中…1,240」 while running; "Not searched yet" / 「まだ検索していません」 | push §4.9 |
| 5 | Comiket Tools · C104 / お役立ち・C104 | **Tool cards** (§4.1.4), two columns: Day-of Checklist / 当日チェックリスト (`checklist`, "3 of 12" / 「12件中3件」 and a progress bar), Getting to Big Sight / ビッグサイトへの行き方 (`tram`), Official Links / 公式リンク (`safari`), Printable Map / 印刷用マップ (`printer`, dimmed without a catalog) | — | a state line on each card | push §4.11, §4.10 |
| 5b | — | Notices / お知らせ | `megaphone` | count; without notices, a subtitle saying when they come and no chevron | push §4.11 (only with notices) |
| | | Color Labels / 色ラベル | `tag` | — | push §4.10 |
| 6 | General / 一般 | Check Clipboard for Links / コピーしたリンクを確認 | `doc.on.clipboard` | `Toggle` | — |
| | | Open a Copied Link / コピーしたリンクを開く | `link` | the system Paste control: "Paste" in the accent colour on a grey capsule, as tall as the switch above, with a 44 pt hit area; while the clipboard holds no text only the word dims and the capsule stays; from xxxLarge text the capsule goes under the title | pastes and opens the location link |
| 7 | — | Storage / ストレージ | `internaldrive` | "1.4 GB", the Storage page's total, measured again each time the root shows | push §4.12 |
| 8 | Support / サポート | Report a Problem / 問題を報告 | `exclamationmark.bubble` | — | sheet (existing `IssueReportScreen`) |
| | | Privacy Policy / プライバシーポリシー | `hand.raised` | `arrow.up.right` | `Link` to the web page |
| | | Licenses / ライセンス | `doc.text` | chevron | push §4.13 |

Footers:

- Section 4: none, unless no catalog is open (below).
- Section 5: none. When the edition has no published notices, the Notices row stays in its place without a chevron and says under its title "Notices for C109 appear here when they're published." / 「C109のお知らせは公開されるとここに表示されます。」 With notices, the count is the row's value, as the Inbox's is. For a Comiket that is over (its last day has ended in Tokyo), no notices will come, so the row is not shown.
- Section 6: "Opens location links that friends send you." / 「友達から届いた位置情報のリンクを開きます。」 Storage has a section of its own so this footer describes only the two link rows.
- Last section: "ComiNavi 2.4 (512)" centred, `.footnote` secondary, selectable (long-press copies, as Settings does).

**No catalog open**: the Favorites rows stay, turned off; the section header reads "Favorites" without the event and the footer says "Open a Comiket catalog first." / 「先にコミケのカタログを開いてください。」 The rows never vanish (audit D2).

**Elsewhere**: Printable Map and Color Labels are in Comiket Tools (§4.10). Event Reminders are in Notification Settings only (§4.7.2). Sign Out and Delete are in Account. There is no hand-built header card (audit B1, B4). The Paste control for location links stays in General until the Map's position menu offers "Open a Copied Link" (audit B11).

The two Favorites rows are peers and have one shape: the title and a status line under it. A trailing status did not fit beside "Find Circles from X" in English and stacked that row alone.

**Loading**: Notification Settings shows the last permission this iPhone saw from the first frame, and updates when the system answers; before the very first answer its value keeps its place unseen. The Favorites rows' status and the Inbox count arrive after the profile; the rows keep their place and only the value appears. Signed in, both Favorites rows hold a blank status line from the first frame until the catalog is open and the stored search is read, so they never change shape while loading; a row that gained its status line later could drop out of the accessibility tree at accessibility sizes while still drawn. The X value reads only the stored results and the catalog circles they name, so it arrives within a second; a load cut short by leaving the page is not kept, and the next visit loads again.

#### 4.1.2 Signed out (demo mode only)

- Row 1 is the account row in its signed-out form: `person.crop.circle.fill` at 60 pt in `.secondary`, as Settings shows "Sign in to your iPhone"; titled **Sign In** / 「ログイン」 in accent text colour, subtitle "Share plans with friends and sync favorites" / 「友達とプランを共有し、お気に入りを同期」. Tap presents the sign-in sheet.
- Notifications: Inbox is off; the section footer says "Sign in to get plan updates." / 「ログインするとプランの更新が届きます。」 Notification Settings stays on (event reminders work signed out).
- Favorites: both rows are off; the footer says "Sign in to copy favorites to Circle.ms and find circles from X." / 「ログインすると、お気に入りのCircle.msへのコピーやXからのサークル検索が使えます。」
- Everything else is unchanged.

#### 4.1.3 Account row

A real `NavigationLink` row in its own section, like the Apple Account row in Settings:

- 60 pt avatar (photo, or the monogram on the member colour from the person's own user ID).
- Title: display name `.title3.semibold`, one line.
- Subtitle `.subheadline` secondary, the first that applies:
  1. The service answered 401, to a load or to a sent change: "Sign in again to send your changes" / 「変更を送信するには再ログインしてください」 while a change waits, otherwise "Sign in again to make changes" / 「変更するには再ログインしてください」 (tap presents sign-in instead of pushing Account).
  2. A name or photo change waiting for a connection: "Will update when you're online" / 「オンラインになると更新されます」.
  3. Otherwise: "Name, photo and sign-in" / 「名前・写真・ログイン」.
- While the profile is loading for the first time: the real row with placeholder text and a placeholder avatar, `.redacted(reason: .placeholder)`, so its height does not change when the profile arrives; the row is still tappable.
- The avatar keeps its last image while it reloads (no placeholder flash), and its cache key is the avatar URL, not the profile revision, so a name change does not re-download it (audit C1).

#### 4.1.4 Tool cards

The owner asked for components made for the app where a stock row only names a page (feedback 2026-12-18, W8.6: "you don't have to build everything from native components"). The four tools people open on the day are cards in a two-column grid, one column at accessibility text sizes (`ProfileToolCardGrid`, `ProfileToolCard`). The grid is a list row of its own with no row background, so the cards sit on the grouped background as the account card does; Notices and Color Labels stay rows, in a section of their own under it, because a row under a clear grid row lost its top corners.

- Card: `secondarySystemGroupedBackground`, continuous radius 24 (`Radius.panel`), 12 pt padding, at least 112 pt tall. Top: the glyph on a 32 pt plate tinted with the accent at 14 %, the glyph 58 % of the plate in the accent (the row plate rule of §2); no chevron, because the whole card is the target. Bottom: the title in `.body.semibold`, wrapping; under it one line in `.footnote` secondary on every card, so all four have the same rhythm: the checklist's "3 of 12" / 「12件中3件」 and a `ProgressView(value:)` in the accent, "Directions and address" / 「経路・住所」, "Official sites and X" / 「公式サイト・X」, "Your favorites as a PDF" / 「お気に入りをPDFで」.
- Each card is one `Button` that sets the opened tool, which a `navigationDestination(item:)` on the list pushes (a `NavigationLink` in a list row draws the list's own chevron beside the card), and one accessibility element ("Day-of Checklist, 3 of 12"); it dims to 60 % while pressed and to 45 % when off (Printable Map without a catalog). The accessibility identifiers are those of the former rows.
- Settings stay rows: a value that is changed in place (toggles, pickers) is a row of a `List`, as in Settings.

### 4.2 Account

Push. Inline title "Account" / 「アカウント」. `List`, inset grouped. The only things friends see, the name and the photo, are edited right here.

1. **Photo and name** (two sections, so the Name card keeps its own rounded corners):
   - A clear row in a section of its own, centred: the avatar at 88 pt and under it **Change Photo** / 「写真を変更」, a `Menu` (accent text colour, 44 pt): "Choose Photo" / 「写真を選択」, "Take Photo" / 「写真を撮る」 (hidden without a camera), and, when a photo exists, a divider and "Remove Photo" / 「写真を削除」 (destructive). Remove Photo asks in place (§1.7): the avatar shows the initial that people will then see, and Change Photo gives way to "Remove your photo?" / 「写真を削除しますか？」, "People in your shared plans will see your initial instead.", **Cancel** and **Remove Photo**, centred, the buttons at most 360 pt wide. "Choose Photo" sets a flag that presents `.photosPicker(isPresented:)` (`.images`, one item), because a `PhotosPicker` cannot be a menu item; then the crop (§4.4). "Take Photo" presents the camera (`UIImagePickerController`, `.camera`, `allowsEditing = false`), then the crop. "Use Google Photo" / "Use Apple Photo" appear only when the server can re-import the provider avatar (§7); hidden in v1.
   - **Name** row: a `TextField` with the label "Name" / 「名前」 (`LabeledContent` style), `.textContentType(.nickname)` (never `.name`, audit E7), `.submitLabel(.done)`. Rules in §4.3.
   - Footer, one line: "Shown to people in your shared plans." / 「共有プランのメンバーに表示されます。」
2. **Sign-In Methods** / 「ログイン方法」, plain values, no links:
   - Circle.ms — the account email, or "Not Linked" / 「未連携」. Copying favorites lives on its own page (§4.8), so signing in and copying are never mixed.
   - Apple — "Hidden email" / 「メール非公開」 for a private relay address, otherwise the email. Shown only when linked.
   - Google — the email. Shown only when linked.
   - Every row has the same shape at a given size: the name and the value side by side, or from xxxLarge the value under the name.
   - An email keeps one line, cut in the middle, until accessibility sizes, where it wraps. It breaks only before "@" and ".", never with a hyphen inside a word, which would read as part of the address. The break points are invisible characters in the drawn text only; VoiceOver reads the address as stored. The Circle.ms page shows its address the same way.
   - Footer: "You can sign in with any of these." / 「どの方法でもログインできます。」 Never an environment string (audit C4).
3. **Sign Out** / 「ログアウト」: red text, centred, alone in its section → §4.5.
4. **Delete Account…** / 「アカウントを削除…」: red text, alone in its section → §4.6. Footer: "Deletes your ComiNavi account. Your Circle.ms account is separate and isn't affected." / 「ComiNaviのアカウントを削除します。Circle.msのアカウントは別のもので、影響はありません。」 Shown for every signed-in account, including a legacy session without a profile (audit G4).

### 4.3 Saving the name and photo

**Name**:

- The row is the label "Name" and a one-line field side by side, trailing-aligned, at every length; at accessibility sizes the field goes under the label. The row never changes shape while typing. Focus puts the caret after the name, wherever the tap landed in the row, so typing never goes in front of it.
- Saves when the field loses focus, Return included, and when Account closes with the keyboard up (Back, another tab), once, if the person typed and the name is valid. A name that can't be saved when the page closes is said in a toast, "Your name wasn't changed" / 「名前は変更されませんでした」 with the reason, since the footer is gone; an emptied field keeps the saved name, which it showed as its placeholder. A field left empty or whitespace-only when focus leaves goes back to the saved name, and the footer shows "Enter a name." / 「名前を入力してください。」 in red until the person types again; restoring the field and the saved name arriving never clear it (`ProfileNameEditor`). A name over 80 characters when focus leaves also goes back, with "Use 80 characters or fewer.".
- Up to 80 characters. Above 60, the footer shows a counter "64/80" (`.footnote.monospacedDigit()` secondary) at the trailing end of the footer's one line, on the same baseline as the hint or the message; red above 80 with "Use 80 characters or fewer." / 「80文字以内で入力してください。」; Return does nothing while it is over: SwiftUI ends editing on Return, so the field takes the focus straight back and keeps the text (`ProfileNameUITests`). These messages come from a profile error type, never `SharedPlanError` (audit E1).
- Esc on a hardware keyboard restores the saved name.

**Photo**: Choose in the crop sends it at once. While it uploads, a 3 pt progress ring in the accent colour runs around the avatar; the avatar already shows the new photo.

**Pending changes** (`CominaviProfileStore`, `CominaviProfile.swift:146` and `:395-420`): a change has one kind (display name, avatar upload, avatar delete), a request ID and a base revision.

- The store holds at most one pending change per kind. A new change replaces a pending change of the same kind **only if that change was never sent**; once sent, the new change waits behind it, so exactly-once replay holds when a response was lost (audit E6).
- When a name and a photo are both pending, the name is sent first; the photo's base revision is filled from the name's acknowledgement before its first send.
- Offline, or a send fails for a connection reason: the change stays queued, the account row says "Will update when you're online", and nothing is shown as an error (audit E5).
- A send that the service refuses for the session (401 after the client's own refresh) ends the session as a load does; the change stays queued for after signing in, and the account row says "Sign in again to send your changes".
- A server rejection shows under the field (name) or under Change Photo (photo) in red, in plain words, with **Try Again**: "This photo couldn't be used. Try another one." / 「この写真は使えません。別の写真を試してください。」 When one of two pending changes is rejected: "Name saved. The photo couldn't be used." / 「名前は保存しました。写真は使えませんでした。」

### 4.4 Move and Scale (photo crop)

Full-screen cover after a photo is chosen. Built on `UIScrollView` zooming the image view (`viewForZooming`), as dx §12.2 #24 requires: it zooms about the pinch, rubber-bands and springs back, decelerates, and double-tap zooms in on the spot and back out.

- The picked image is downsampled with ImageIO (`CGImageSourceCreateThumbnailAtIndex`) to at most 4096 px on its long side before display; a 48 MP photo would otherwise decode to about 190 MB.
- Background black; status bar light. The dark scheme is set inside the cover only (`environment(\.colorScheme)` and `toolbarColorScheme`), so the Account page behind it never turns dark while the cover dismisses.
- A circular mask: everything outside a circle of diameter `min(width, height) − 40` is dimmed to 55% black; the circle has a 1 pt white hairline at 40%.
- `minimumZoomScale` = the scale at which the photo's shorter side equals the circle's diameter; `maximumZoomScale` = 8× that, or the scale at which one image pixel equals one point if larger. `contentInset` keeps the circle covered at every position, so no clamping code exists. Opens at the minimum scale, centred.
- On a size change (iPhone rotation, iPad window resize), the minimum scale and insets are recomputed and the same part of the photo stays under the circle.
- Top: **Cancel** / 「キャンセル」 (leading) and **Choose** / 「選択」 (trailing), system bar buttons on a clear bar. Bottom, above the home indicator: "Move and Scale" / 「移動と拡大縮小」 `.subheadline` white at 70%.
- Choose renders the visible square under the circle at 1024 × 1024 px, JPEG quality 0.85, on **white** for transparent images (audit E8), dismisses, and sends the photo (§4.3).
- The geometry (minimum scale, insets, the crop rectangle from offset and zoom) is a pure `AvatarCropGeometry` type with unit tests.
- VoiceOver: the scroll view is one adjustable element "Photo position" / 「写真の位置」 whose increment and decrement zoom in and out; Choose has the hint "Uses the photo as shown." / 「表示どおりに使います。」
- iPad: the circle is at most 520 pt across, centred.

### 4.5 Sign out

Account's Sign Out opens a small sheet, as tall as its content (`.height` detent measured from the content and the bars; it scrolls when the text is larger than the screen). `NavigationStack` with no title in the bar; close at the leading edge (`Button(role: .close)` on iOS 26, "Cancel" on iOS 18). Page background `systemGroupedBackground`.

- **Header**: the person's avatar at 56 pt, then "Sign out of ComiNavi?" / 「ComiNaviから / ログアウトしますか？」 in `.title2.bold` (a header for VoiceOver), a `PhraseText` whose Japanese marks its break before the verb, so 「か？」 never stands alone on a line, then `.body` secondary "Signed in as Mika" / 「Mikaとしてログイン中」.
- **One card** of rows, each a glyph on the first line, the title and an optional `.subheadline` secondary line, with separators that start under the text:
  - `checkmark.icloud` green: "Your plans and favorites stay in your account" / 「プランとお気に入りはアカウントに残ります」, "Sign in again, here or on another device, to pick up where you left off."
  - `iphone` secondary: "Copies on this iPhone are removed" / 「このiPhone上のコピーは削除されます」.
  - Only when there are unsent profile changes, `exclamationmark.triangle.fill` orange: "2 changes haven't reached ComiNavi yet. Signing out loses them." / 「2件の変更がまだComiNaviに届いていません。ログアウトすると失われます。」
- **Bottom**: **Sign Out** / 「ログアウト」, a large destructive button (`ActionButtonStyle(role: .destructive, size: .large)`: red text on a pale red fill, 50 pt), pinned under the card.
- Signing out runs in the sheet: the button reads "Signing Out…" with a spinner and is off, and the sheet can't be closed. A failure shows its sentence in red under the button, which then reads **Try Again**. Success closes the sheet and Account; while the sheet slides away it keeps the avatar, the "Signed in as" line, the unsent row and "Signing Out…" as they were when the button was tapped.

### 4.6 Delete Account

Sheet, `.large`, NavigationStack. The bar has no title while the page's own title is in view; once it scrolls under the bar, the bar shows "Delete Account" inline and, on iOS 26, is backed the way the delete bar is: the page's grouped background, and under it a fade of about one line of body text, so the cards dissolve into the bar instead of showing through it, blurred, behind the title and the close button (decision 82). At the top of the page the bar is clear, with the system's soft edge. Close is `SheetCloseButton(fallback: .cancel)` at the leading edge (`.cancellationAction`): the system's round glass "x" on iOS 26 and later, neutral, read as "Close", and "Cancel" before iOS 26. It sits where a task sheet's Cancel sits, because closing this sheet is deciding not to delete (decision 80), and it is off while the deletion runs. Replaces the two-page cover with 20 s of countdowns (audit G2). It is a task page, not a settings list: a `ScrollView` on the grouped background, the column at `ReadableWidth.form`, with cards (`.surface(.card)`) under plain-language headings, and one control at the bottom. Nothing on it looks like a row that can be tapped.

1. **Header**: `person.crop.circle.badge.xmark` in red at `.largeTitle`, then the title "Delete Account" / 「アカウントを削除」, one line on an iPhone in every language (`Font.focusedSurfaceTitle`, a header for VoiceOver), then `.body` secondary "Your account and what's saved in it are removed from ComiNavi. This can't be undone." / 「アカウントと保存したデータがComiNaviから削除されます。元に戻すことはできません。」
2. **Plans you own** / 「自分がオーナーのプラン」: first after the header and always shown, so the page says what happens to plans other people are in before it lists anything else, and the warning is on screen above the delete control without scrolling (`AccountDeletionImpact.PlanCheck`). The sheet fetches the plan list from the server first (`SharedPlanStore.refreshPlansForDecision`: a refresh another screen started is waited for and followed by its own), then loads the owned plans' members side by side (`AccountDeletionImpact.check`). Only what arrived in this check counts: a cached plan list or member list never decides what the card says.
   - While that runs: one card row with a spinner and "Checking your plans…" / 「プランを確認しています…」 in secondary text. The delete control is off, and its caption says "You can delete once your plans are checked." / 「プランの確認が終わると削除できます。」, so nobody decides before the warning could appear.
   - Active plans you own with other active members, or whose members couldn't be loaded (`AccountDeletionImpact.ownedPlans`): a first row with an orange `exclamationmark.triangle.fill`, "2 plans end for everyone in them" / 「2件のプランが全員分削除されます」 in `Font.rowTitle`, and "To keep one going, first make someone else its owner in Shared Plans." / 「続けたいプランは、先に共有プランでほかの人をオーナーにしてください。」 (for one plan, "To keep it going, …" / 「このプランを続けたい場合は、…」). Then one row per plan, aligned with the text above: the plan's name, and "Shared with 5 other people" / 「他5人と共有中」 or "Members couldn't be loaded" / 「メンバーを読み込めませんでした」, so a plan that ends is never left out. The rows are plain; the owner change happens in the plan's People and Settings in the Shared Plans tab.
   - No plan ends for anyone else: one row with a green `checkmark.circle`, "No plan ends for anyone else" / 「ほかの人のプランがなくなることはありません」.
   - The plan list couldn't be fetched (offline, a server error, or a session whose identity isn't verified): an orange `exclamationmark.triangle` row, "Plans you own end for everyone in them" / 「自分がオーナーのプランは全員分削除されます」, with "Your plans couldn't be checked just now. To keep one going, first make someone else its owner in Shared Plans." / 「いまはプランを確認できませんでした。続けたいプランは、先に共有プランでほかの人をオーナーにしてください。」 The page never claims that no plan ends when it could not check, even when the cache is empty.
3. **What's deleted** / 「削除されるもの」 (`Font.rowTitle` heading over a card). One row per thing, each a red SF Symbol on the first line, the title in `.body`, and where it helps a `.subheadline` secondary line that says what it means; separators start under the text. At accessibility text sizes the symbol sits above the title and the text takes the card's full width, as rows in Settings do, and separators start at the card's padding (decision 81):
   - `person.crop.circle` "Your ComiNavi account and profile" / 「ComiNaviのアカウントとプロフィール」 — "Your name, photo and ways to sign in" / 「名前、写真、ログイン方法」
   - `star` "Your favorites saved to ComiNavi" / 「ComiNaviに保存したお気に入り」
   - `checklist` "Plans you own, archived ones included" / 「自分がオーナーのプラン（アーカイブ済みを含む）」 — "They're deleted for everyone in them." / 「メンバー全員の分が削除されます。」
   - `rectangle.portrait.and.arrow.right` "Your place in plans you joined" / 「参加しているプランのメンバー登録」 — "Those plans go on without you." / 「プランはほかのメンバーで続きます。」
   - `person.2` "Your Find Circles from X results" / 「「Xのフォローからサークルを探す」の結果」
4. **What stays** / 「残るもの」: a green `arrow.triangle.2.circlepath` (the Circle.ms row's glyph on the Profile root), "Your Circle.ms account and its favorites" / 「Circle.msのアカウントとお気に入り」 — "Circle.ms is a separate account." / 「Circle.msは別のアカウントです。」
5. **Bottom bar** (`profileBottomBar`, always attached): **Hold to Delete Account** / 「長押しでアカウントを削除」, a `HoldToConfirmButton`: a 50 pt red capsule, red label on an opaque surface with the 0.12 red tint, that fills with a deeper red from the leading edge while the finger stays down (light haptic at the start) and deletes after 1.5 s (heavy haptic). Letting go early empties it with a spring. While it is off it is a grey capsule with the secondary label, still opaque, never a faded red. Under it, one centred `.footnote` caption whose words change but whose place does not: "This can't be undone." / 「元に戻せません。」 in secondary; after an early release "Keep holding until the button fills." / 「ボタンがいっぱいになるまで押し続けてください。」 in primary. VoiceOver reads it as the button "Delete Account" with the hint "This can't be undone." and deletes on activation. The bar's text stops growing at the second accessibility size (`.dynamicTypeSize(...accessibility2)`), so at the largest sizes it leaves most of the screen to the page. On iOS 26 the bar is backed with the page's grouped background down to the bottom of the sheet, and the backing begins above the capsule as a fade from clear about one line of body text tall (24 pt at the default size, scaled with the page's text by `@ScaledMetric(relativeTo: .body)`, about 75 pt at the largest), then 8 pt of plain page, so at every text size the cards dissolve into the page above the control instead of being cut through a line of text. The page's bottom padding is the backing's whole reach, so the last card scrolls fully clear of it. The system's bottom scroll edge effect is hidden there: its blur let card text show behind the caption, and its hard style drew a straight cut through the last visible row.

After the hold, the capsule stays full and shows a spinner and "Deleting…" / 「削除中…」; Close and the swipe down are off while it runs. Failure puts the reason in the caption in red and turns the capsule into **Try Again** / 「もう一度試す」, a plain tap. Success dismisses into the signed-out state. The durable deletion receipt and local cleanup follow AGENTS unchanged.

Account's **Delete Account…** row (§4.2) opens this sheet directly; no dialog comes before it.

### 4.7 Notifications

#### 4.7.1 Inbox

Push. Inline title "Inbox" / 「受信箱」. Toolbar trailing: a `Menu` with the fixed-width label `line.3.horizontal.decrease` (VoiceOver "Show") holding a `Picker`: "All" / 「すべて」, "Unread" / 「未読」.

- `List`, plain style, sections by day: "Today" / 「今日」, "Yesterday" / 「昨日」, then dates.
- Rows use the grouping of Shared Plans' activity rows (shared plans §5.17) and Profile's own wording (`InboxRowPresentation`). The first line says who did what, with the time trailing as in Mail: "Ren marked 2 bought" / 「Renが2点を購入済みにしました」 · "14:02". The second line says where, with one separator, the one the language uses in the rest of Profile ("・" in Japanese): the plan, then the circle and its day and space when the plan is for the open catalog's Comiket: "Summer run · QP:flapper · Day 1 A04a" / 「Summer run・QP:flapper・1日目 A04a」. A person the plan no longer lists is "A member" / 「メンバー」; a buyer who is the signed-in person is "you" / 「あなた」, and a buyer the plan no longer lists is not named: "Ren changed who buys a purchase". Quantities are totals, as the service stores them. Someone who sets their own share says they will buy: "Hina will buy 1" / 「Hinaが1点買います」, "You'll buy 1" / 「あなたが1点買います」 from your other device. A share of 0 takes the buyer off: "Aoi took Hina off this purchase" / 「AoiがHinaを購入担当から外しました」, "Hina is no longer buying this" / 「Hinaが購入担当を外れました」. A bought count of 0 reads "Sora marked this not bought" / 「Soraが購入済みを取り消しました」. A conflict says "A change in this plan needs review" / 「このプランの変更に確認が必要です」. One row per group; groups never span plans. The row leads with the face of the person who made the change, 32 pt (`SharedPlanFace`: their photo, or their monogram on their member colour, as the plan draws them; "?" for someone the plan no longer lists; your own face for a change from your other device), as Messages leads a conversation with a face (owner feedback 2026-12-18, W7.11). A conflict leads with an orange `exclamationmark.triangle.fill` in a face-sized circle instead, and its headline has no sign of its own. A group that is new on this visit has an accent dot on the face's top-leading corner, a `.semibold` headline, and reads "Unread" to VoiceOver.
- A conflict row's headline starts with an orange `exclamationmark.triangle.fill` drawn as the first glyph of its text, so a wrapped headline and the place line start at the same edge as in every other row; VoiceOver reads the headline without it.
- At accessibility sizes a row is one column, as in Mail: the headline at full width, the place line with no line limit, then the time with the arrow after it. Beside the time, the headline had half the width and wrapped a word per line.
- Rows are `Button`s with a trailing `arrow.up.forward` glyph (`.tertiary`), because a tap leaves this tab: it switches to the Shared Plans tab. Selecting the plan and opening the circle, item or decision needs a route into Shared Plans that the plan screens do not offer yet.
- Opening the Inbox marks every loaded group read at once: the read intents are saved on the device in one batch (`markAllSeen`), so the Inbox row's count clears before the service answers, and the outbox sends them after. A page loaded later, or a group that arrives during the visit, is marked read the same way. The groups that were unread keep their dot and bold headline, and read "Unread" to VoiceOver, until the person leaves the Inbox, so the new rows stay easy to find. The Inbox row's value counts unread groups.
- **Unread** lists every group that was unread at any time during this visit, read ones included, until the person leaves the Inbox, as Mail's Unread filter does (`InboxUnreadFilter`); a group read on an earlier visit is not listed.
- Pull to refresh; infinite scroll with `loadMoreNotifications`.
- Empty: `ContentUnavailableView` "No notifications yet" / 「通知はまだありません」 — "When friends change a plan you're in, it shows up here." / 「参加しているプランを友達が変更すると、ここに表示されます。」
- Load failure with nothing cached: "Couldn't load your inbox" / 「受信箱を読み込めませんでした」 + **Try Again**. With cached rows: the rows stay and a toast says so.

#### 4.7.2 Notification Settings

Push. Inline title "Notification Settings" / 「通知設定」, the same words as its row. `List`, inset grouped.

1. **This iPhone** / 「このiPhone」, depending on the system authorization:
   - Not asked yet: a button row **Turn On Notifications** / 「通知をオンにする」 (accent text) → `requestAuthorization(options: [.alert, .badge, .sound])`, then `registerPushToken`. Footer: "Get told when friends buy your items or a plan needs a decision." / 「友達が欲しい物を買ってくれた時や、プランで決めることがある時に通知します。」
   - Denied: `LabeledContent` "Notifications" / 「通知」 value "Off in Settings" / 「設定でオフ」, then **Open Settings** / 「設定を開く」 (`UIApplication.openNotificationSettingsURLString`).
   - Authorized: `Toggle` "Notifications on This iPhone" / 「このiPhoneで通知を受け取る」 bound to the push installation: on → `registerPushToken`, off → `disablePushDevice` (`CominaviServiceClient.swift:1496`, `:1537`). Footer: "Your inbox keeps everything either way." / 「どちらの場合も受信箱にはすべて残ります。」
   The ask happens here, or from Needs Your Attention while you are in a plan (§4.14); it never depends on turning on an event reminder (audit A2). A one-time prompt after joining or creating a plan belongs to the Shared Plans flows.
2. **Event Reminders · C104** / 「イベントのリマインダー・C104」 (moved from Toolbox; only for a published edition): the existing reminder toggles. Without an edition: one row, "Event Reminders" / 「イベントのリマインダー」 with "Reminders for C109 appear here when the schedule is published." / 「C109のリマインダーはスケジュールの公開後に表示されます。」 under it, and no section header. For a Comiket that is over there is no reminders section at all.

There is no per-plan level ("Everything" / "My Items and Decisions" / "Off") in v1: it is a server preference per member and plan that does not exist yet (§7). When it does, a **Shared Plans** section with one `Picker(.menu)` row per active plan goes between This iPhone and Event Reminders.

Updates from favorite circles have no switch in v1 (§7): the server stores `notificationsEnabled` on each favorite, so a device switch could neither cover favorites added later nor agree across devices.

### 4.8 Copy Favorites to Circle.ms

Push from the root row "Copy Favorites to Circle.ms", and from Needs Your Attention. The single place for the Circle.ms link, its health and the favorites copy (audit A3, A4, C5). It is a page of its own design, not settings rows (decision 59): a `ScrollView` on the grouped background, one column of cards (`.surface(.card)`, 16 pt radius) with `Spacing.sectionGap` between groups and the 20 pt screen gutter, `ReadableWidth.form` on iPad. The code is `CirclemsLinkScreen`; what the status card says is `CirclemsPageStatus`, a value built from the copy store with a unit test for every state.

**Header** (both states), centred:

1. A picture of the copy: the ComiNavi tile (the app's logo on white) and a Circle.ms tile (the letters "C.ms" in `.system(.heavy, design: .rounded)` accent on a 12% accent tint over the card fill; the service's name, not its logo and not a generic globe), 64 pt rounded squares (radius 22.5% of the side, hairline), each with its name under it in `.footnote` medium secondary, and the line between them carrying a 30 pt badge. The line and badge show the state: before linking a dotted grey line and `link` on grey; copying on, a solid accent line and a lime badge with `star.fill`; a copy running, a dotted accent line that moves toward Circle.ms and `arrow.right` on lime; copying off, a dotted grey line and `pause.fill`; something needing the person, a dotted orange line and `exclamationmark` on pale orange. The tiles grow with the text up to 84 pt. The picture is decorative (hidden from VoiceOver).
2. **Copy Favorites to Circle.ms** / 「お気に入りをCircle.msにコピー」, `.title2.bold`, the row's own name. Hidden from VoiceOver: the bar's title is the page's one heading.
3. `.subheadline` secondary: "Circles you favorite in ComiNavi are added to your Circle.ms favorites too." / 「ComiNaviでお気に入りにしたサークルが、Circle.msのお気に入りにも追加されます。」

The navigation bar is inline and empty until the header's title scrolls under it; then it shows the same title.

At accessibility sizes the header is only the sentence, leading-aligned, before Circle.ms is linked, and nothing once it is; the bar always shows the title. The status card is then the first thing on the page (decision 62).

**Not linked**:

1. Header, with the "link" picture.
2. If linking failed, an `InlineBanner` (warning) with the reason, under the header. The Link button stays in the bottom bar wherever the page is scrolled, so when the banner appears out of sight the page scrolls to it, and VoiceOver announces the reason (decision 65). Cancelling the Circle.ms page is not a failure.
3. One card of facts, each a glyph in the accent colour, a `.headline` title and a `.subheadline` secondary sentence, divided by inset separators:
   - `checkmark.shield` **Nothing on Circle.ms is deleted** / 「Circle.msのお気に入りは削除されません」 — "Copying adds and updates favorites on Circle.ms. It never deletes favorites you made there."
   - `person.2` **Bring Circle.ms favorites into a shared plan** / 「Circle.msのお気に入りを共有プランに取り込む」 — "Add the circles you saved on Circle.ms to a plan with friends." / 「Circle.msで保存したサークルを、友達とのプランに追加できます。」 (Shared Plans' Add from Favorites.)
   - `lock` **Your password stays with Circle.ms** / 「パスワードはCircle.msだけが扱います」 — "You sign in on Circle.ms's own page. ComiNavi keeps the connection on its server and never shows your Circle.ms password to anyone."
4. Bottom, always attached (`profileBottomBar`, as Find Circles from X): **Link Circle.ms Account** / 「Circle.msアカウントを連携」 in the lime capsule → the existing `ASWebAuthenticationSession` link flow. While linking: "Linking…" / 「連携中…」 with a spinner in the capsule. Off until the account is verified.

**Linked**, top to bottom:

1. Header, with the picture in the state of the status card.
2. **Status card**. A glyph on the first line of a headline, a line under it, and sometimes a smaller line, then a divider and the switch. The glyph has a 28 pt column (scaled with `.title3`), so the headline starts at one x in every state. The headline is `.headline` primary in every state; the glyph and the picture carry the colour. The words take the height of the tallest state the card can show (`CirclemsPageStatus.everyState`, drawn hidden behind the current one) and sit in the middle of it, so the switch and Copy Now never move when a copy starts, ends or fails (decision 55):

   | State | Glyph | Headline | Under it | Small line |
   |---|---|---|---|---|
   | On, nothing copied yet | `checkmark.circle.fill`, accent | "Copying is on" / 「コピーはオン」 | "Favorites you change are copied a moment later." | — |
   | On, after a copy | same | "Copying is on" | "Last copied Today 14:02" / 「最終コピー 今日 14:02」 | "3 added, 1 updated" / 「3件追加、1件更新」 |
   | Off | `pause.circle.fill`, secondary | "Copying is off" / 「コピーはオフ」 | "Turn it on below, or copy once with Copy Now.", or the last copy as above | the last copy's counts, if any |
   | A copy running | `arrow.triangle.2.circlepath.circle.fill`, accent, turning | "Copying to Circle.ms…" / 「Circle.msにコピー中…」 | "This takes a few seconds." | — |
   | Circle.ms refused the connection (`provider_credential_unavailable`) | `exclamationmark.triangle.fill`, orange | "Couldn't connect to Circle.ms" / 「Circle.msに接続できませんでした」 | "Try Copy Now later. If this keeps happening, sign in again." / 「しばらくしてから「今すぐコピー」をお試しください。続く場合は再ログインしてください。」 | "Tried to copy Today 14:02" / 「今日 14:02にコピーを試しました」 |
   | Circle.ms asked for sign-in | same | "Sign in to Circle.ms again" / 「Circle.msに再ログインしてください」 | "Circle.ms asked you to sign in again. Copying is paused until you do." | — |
   | Another failure | same | "The last copy didn't finish" / 「前回のコピーは完了しませんでした」 | the reason: "Check your connection, then try Copy Now." / "Sign in to ComiNavi again to copy." / "The copy didn't go through. Try again later." | "Tried to copy Today 14:02" |

   The service's own message is never shown. The headline and the lines change at once, without a crossfade; only the glyph and the picture animate.

   Under the divider, the switch **Copy Automatically** / 「自動でコピー」 with "A moment after you change favorites, and when you open ComiNavi." / 「お気に入りを変更した少し後と、ComiNaviを開いたときにコピーします。」 in `.footnote` secondary under its title. Turning it on copies at once. It turns on automatic copying through the service's one-shot sync, the same call as Copy Now. `CirclemsAutoCopy` runs it 20 seconds after this device's favorite changes reach ComiNavi (and at least 2 minutes after the last attempt), and when the app becomes active, a catalog opens or the account is verified, if the last attempt is 10 minutes old or more. It runs whichever tab is open and never while Circle.ms asks for sign-in. A copy first sends this device's unsent changes, and a change the last copy already carried, including one its own sync sent, is not copied again; once a copy has begun, a later change schedules its own copy rather than cancelling it. The client-side mirror in `BookmarkSyncCoordinator` stays off (decision 35).
3. **Actions**, under the card: one full-width button in one place, and sometimes a text button under it:
   - **Copy Now** / 「今すぐコピー」 (secondary): in every state but a Circle.ms sign-in request, which no copy gets past. While a copy runs it stays in its place, turned off, with a spinner before its title. Off without an open catalog, with "Open a Comiket catalog first." under the buttons.
   - **Sign In Again** / 「再ログイン」: the lime primary button in Copy Now's place, and the only action, when Circle.ms asked for sign-in; a tertiary text button (accent, no fill) centred under Copy Now when the connection was refused, because the service sends that code both when Circle.ms refuses to renew the connection and when it can't be reached (§7), so signing in is offered, not required, and automatic copies go on. Under Copy Now rather than beside it, so Copy Now keeps its width and its place.
   - A failed sign-in shows its reason in an `InlineBanner` (warning) under the buttons, brought on screen and announced as before linking.
4. **Account card**: `person.crop.circle.fill` and "Circle.ms Account" / 「Circle.msアカウント」 over the address. The address keeps one line, cut in the middle, until accessibility sizes, where it wraps (§4.2).
5. **Facts card**: `star` **ComiNavi always keeps your favorites** / 「お気に入りはいつもComiNaviに保存」 — "They stay in your ComiNavi account whether copying is on or off." (ComiNavi is the canonical destination, AGENTS); `checkmark.shield` **Nothing on Circle.ms is deleted** — as above.
6. **Unlink Circle.ms** / 「Circle.msの連携を解除」 (destructive button): only when the server offers unlinking (§7); hidden in v1. When Circle.ms is the only sign-in method it is off, with "Circle.ms is how you sign in, so it can't be unlinked." / 「Circle.msでログインしているため解除できません。」 under it.

At accessibility sizes every glyph goes above its text, as Settings puts its icons. There the status card fits its words instead of keeping the tallest state's height, which would leave half a screen of blank card, and the card fills the first screen, so Copy Now and the switch are tapped with its headline out of sight. While a copy runs and the buttons are on screen, the page scrolls by any change in the card's height, so the buttons stay under the finger and Copy Now's spinner says the copy is running. When the card then shows a result (any new state but a running copy) and its top is out of sight while the card or the buttons are on screen, the page scrolls, animated (at once with Reduce Motion), until the card's top is 12 pt under the bar (decision 65). While neither the card nor the buttons are on screen, the page stays where the person put it. `CirclemsPageScroll` decides where the page goes, with a unit test per case.

VoiceOver announces the card's words when a copy ends, at every text size: its focus stays on the button that was tapped.

Fixtures: `-cominavi-scenario team` is linked with copying off; `signed-in` is not linked; `-cominavi-scenario-circlems refused|sign-in|offline` makes every copy fail as a refused connection, a Circle.ms sign-in request or no connection (`docs/agent-debugging.md`). `CirclemsPageUITests` drives the page in those scenarios.

### 4.9 Find Circles from X

One name everywhere: row, title and copy say **Find Circles from X** / 「Xのフォローからサークルを探す」. You never sign in to X, so nothing says "import" or shows an @name as if it were a linked account (audit F5). A push with four states in one `List`, never full-screen hero surfaces (audit F9). The search runs in a store, not the view: leaving the page does not cancel it, and the Profile row shows its progress (audit F10).

#### 4.9.1 Start

`List`, inset grouped, inline title "Find Circles from X".

1. Header (clear row): `.title3.bold` "Find circles an X account follows" / 「Xアカウントがフォローしているサークルを探す」; `.subheadline` secondary "Matches are made with the C104 catalog." / 「C104のカタログと照合します。」
2. **X Username** / 「Xのユーザー名」: a `TextField` with a leading "@" (`.secondary`) and the placeholder "username" / 「ユーザー名」, so the header is not repeated in the field (VoiceOver reads the field as "X Username"), no text content type, `.keyboardType(.asciiCapable)`, `.autocorrectionDisabled()`, `.textInputAutocapitalization(.never)`, `.submitLabel(.search)`. Inline validation as the footer, red, only after typing has stopped for a second: "Use letters, numbers and _ (up to 15)." / 「英数字と _ で15文字まで入力してください。」
3. Footer of the field section (privacy, audit F6): "Any public account works, and you don't sign in to X. ComiNavi's server looks up to 5,000 follows through a third-party service; the matches stay on this iPhone. You can search once every 6 hours." / 「公開アカウントなら誰でも可能で、Xへのログインは不要です。ComiNaviのサーバーが外部サービス経由で最大5,000件のフォローを取得し、照合結果はこのiPhoneにだけ保存されます。検索は6時間に1回までです。」
4. Bottom, always attached (`safeAreaBar` with a `.glassProminent` capsule on iOS 26, `safeAreaInset` on a `.bar` slab on iOS 18): **Find Circles** / 「サークルを探す」 (lime, near-black label, 50 pt), disabled until the username is valid and while the cooldown runs. Disabled, the capsule is the system's grey and its label is the primary label at 60% in light and 85% in dark (4.5:1 or more on that grey in light and dark, `ProfileBottomBarTests`), not the near-black label meant for lime. The time the cooldown ends is never only in the capsule: Change Account… is off while it runs, so the start page meets the cooldown only after a refused search, whose issue row says "You can search again at 20:02." / 「20:02から再検索できます。」 in primary text.

Signed out, the Profile row is off, so this page is never shown signed out.

#### 4.9.2 Searching

Same page; the field section's content is replaced in place (container kept, height animated):

- One card, not settings rows (owner feedback 2026-12-18, W8.8: the rows read as "ugly"): `.headline` "Checking @mika_cm's follows" / 「@mika_cmのフォローを確認中」; under it a 6 pt capsule track with a lime segment that keeps sliding across (`XSearchActivityBar`; with Reduce Motion it holds still in the middle); then two count tiles side by side on `tertiarySystemFill`, each a `.title2.bold` rolling number over a `.footnote` label: "Accounts checked" / 「確認したアカウント」 "1,240"; "Circles found" / 「見つかったサークル」 "18". The card is one accessibility element.
- No percentage and no share in the bar: the total is unknown until the end, so a bar against 5,000 lies (audit F4); the bar shows only that the search is alive.
- Bottom: **Stop** / 「中止」 (secondary capsule). Stop asks "Stop the search? It won't count toward the 6-hour limit." only if the server confirms that a cancelled search does not advance the cooldown (§7); until then Stop stops at once and says nothing about the cooldown.
- Matching: the catalog is indexed by the X handles in its circles' links once per search, while the first page of follows is on its way (`FollowingCircleHandleIndex`); each page then only looks up its accounts.

#### 4.9.3 Review matches

When the search finishes, the page shows the review:

1. **Summary** (clear row): `.headline` "18 circles found" / 「サークルが18件見つかりました」; `.subheadline` secondary on two lines, who then where and when: "@mika_cm follows 1,240 accounts" / "C104 · Today 14:02" (「@mika_cmのフォロー1,240件」/「C104・今日 14:02」) (audit F7). Under it, always on the page, two `.chip(tone: .inset)` buttons: **Search Again** / 「もう一度探す」 and **Change Account…** / 「アカウントを変更…」, side by side or stacked when they do not fit. During the 6-hour wait both are off and a `.footnote` line under them says "You can search again at 20:02." / 「20:02から再検索できます。」 (owner feedback 2026-12-18, W8.10: the next steps were hidden in the ••• menu, where he could not find them).
   - With no match, the summary leads with a large `magnifyingglass` glyph and says why under "No circles found" / 「サークルは見つかりませんでした」: "None of these accounts has a space in the C104 catalog." / 「C104のカタログにスペースがあるアカウントはありませんでした。」 (W8.8: three lines on an empty page).
2. **Favorite color** / 「お気に入りの色」: a `Picker(.menu)` row listing the nine colours with their label names, the selected one showing its swatch with a 4 pt margin before the name ("Orange · Must buy" / 「オレンジ・必須」) (audit F9).
3. **Results** grouped by day, then hall, in walking order; section headers "Day 1 · East 1–3" / 「1日目・東1–3」.
   - Row: circle cut 36 × 51 (radius 6); name `.headline`; `.footnote` secondary "East A04a · @qp_flapper" with "+2" when several X accounts matched (the full list in the circle detail); trailing **selection**. At accessibility sizes the cut is left out, the name has no line limit, and the status, place and handle take a line each; the handle stays on its line whole, scaled down to 70% at most, because a break inside it reads as two names:
     - Not yet a favorite: a checkbox (`circle` / `checkmark.circle.fill` in accent), selected by default, 44 pt target. Unselect it to skip a wrong match.
     - Already a favorite: `star.fill` in its colour and the subtitle "Already a favorite" / 「お気に入り済み」; no checkbox, and nothing will recolour it (audit F2).
   - Row tap (outside the checkbox) → circle detail (push).
   - Trailing swipe "Not a Match" / 「違うサークル」 hides the match locally; it is mirrored as the VoiceOver action and as a button in the circle detail's "Found on X" line.
4. **Bottom**: **Add 15 to Favorites** / 「15件をお気に入りに追加」 (count = selected rows). Disabled at 0 with "Select circles to add" / 「追加するサークルを選択」.

#### 4.9.4 Done and later visits

- After adding: the list scrolls back to the summary row, which reads "Added 15 to favorites" / 「15件をお気に入りに追加しました」, and the bottom capsule that said Add becomes **Undo** / 「取り消す」 (secondary, valid until you leave the page). Undoing brings the review and its Add capsule back. No toast on top of it (audit F8). **Show in Explore** (Explore with the favorites filter) comes when Explore exposes that filter.
- Rows then show a star toggle instead of the checkbox. The star toggles both ways: filled removes the favorite, empty adds it in the selected colour (audit F1). VoiceOver says "Favorite" / "Not a favorite" with the action "Add to Favorites" / "Remove from Favorites".
- Later visits open on the review while the stored search still has matches that are not favorites and nothing has been added from it (the result is kept per Comiket, and adding records the search it came from); otherwise on the results. There is no toolbar menu: Search Again and Change Account… are the chips under the summary (Change Account… goes back to Start), and **Clear Results** / 「結果を消去」 is a destructive row in the last section of the page, with the footer "Your favorites stay as they are." / 「お気に入りはそのまま残ります。」 (it clears the local list only, not favorites). Clearing takes effect at once and the page goes back to Start, which then opens with a row "Cleared the results for @mika_cm" / 「@mika_cmの結果を消去しました」 and an **Undo** / 「取り消す」 chip (`.chip(tone: .inset)`) beside the text, or under it, leading-aligned, at accessibility text sizes; Undo stores the results again and brings back the page as it was, selection included. Like Undo after Add, it lasts until the page closes or a new search starts.
- Errors stay on the page as a section with the reason in plain words and **Try Again**, not a toast (audit D3). Server messages are mapped to localized text by error code; an unknown code shows "The search didn't finish. Try again in a few minutes." / 「検索が完了しませんでした。数分後にもう一度お試しください。」 Rate limit: "You can search again at 20:02." An account that doesn't exist has no error code of its own yet (§7), so it reads as "didn't finish".
- The trailing swipe "Not a Match" and its VoiceOver action are on the result rows; the "Found on X" line in the circle detail is not in v1.

### 4.10 Printable Map and Color Labels (in Comiket Tools)

Both are rows of the Comiket Tools section of the Profile root, each a push to the existing screen, titled like its row ("Printable Map", "Color Labels"). Printable Map is off, with the section footer "Open a Comiket catalog first.", while no catalog is open.

The screens themselves are unchanged in v1. Their next version:

- **Printable Map** shows the PDF itself (`PDFKit` `PDFView`, page thumbnails at the bottom) with **Share** / 「共有」 in the toolbar (audit I3). A summary line above the PDF: "C104 · 23 favorites · 4 pages". Hall names are shown in the UI language ("West 1–2", not 西12). Loading: a page-shaped placeholder.
- **Color Labels**: saves as you type (debounced 0.5 s) to the existing store, with no Save button and nothing lost on Back (audit I2), and the PDF toolbar loses its second entry point.

### 4.11 Comiket Tools

The Toolbox hub is gone; its entries are rows in the Profile root (audit A5). Each opens the existing screen, restyled to system rows:

- **Day-of Checklist** — the checklist, per event (the store keys ticks by Comiket number so last summer's ticks don't carry over, audit H2). Trailing count on the root row.
- **Getting to Big Sight** — transit and the "Copy Venue Address" / 「会場の住所をコピー」 action.
- **Official Links** (searchable), **Notices** — as today.
- **Event Reminders** are in Notification Settings (§4.7.2), their one home.
- Edition data (dates, notices, reminders) comes from the hard-coded C108 table in v1; it should come from the catalog or service for the open Comiket (audit H1). Without data for the open Comiket the rows that need it are hidden and the section footer says when they appear ("Notices for C104 appear here when they're published.").

### 4.12 Storage

Push. Inline title "Storage" / 「ストレージ」. Replaces Image cache (audit I1, B12).

1. **Summary** (clear row): one stacked bar of catalogs vs images vs other, with a legend in which each part has a dot in its segment's colour before its words, as in the iPhone Storage page ("● Catalogs 1.1 GB  ● Images 280 MB  ● Other 12 MB" on one line, or one per line when they don't fit) and the total "1.4 GB" `.title3.bold`.
2. **Catalogs** / 「カタログ」: one row per downloaded event, "C104", value "412 MB", subtitle "In use" / 「使用中」 for the open catalog. Swipe to delete. The row then asks in place (§1.7): "Remove the C104 catalog?" / 「C104のカタログを削除しますか？」, "This frees 412 MB. You can download it again." and **Cancel** / **Remove Catalog**. The open catalog can't be removed: its footer says "The open catalog can't be removed. Open another Comiket first." With no downloads: "No downloaded catalogs".
3. **Images** / 「画像」: `LabeledContent` "Saved images" / 「保存した画像」 "280 MB"; `Picker(.menu)` "Keep up to" / 「保存する上限」 with 256 MB, 512 MB, 1 GB (default), 2 GB, applied as one combined limit split 2 : 1 : 1 across the circle-cut, artwork and profile-picture caches (`ImageStorageLimit`; a limit saved by the old per-cache page reads as the nearest choice); **Clear Images** / 「画像を消去」 (red text row; asks in place, §1.7: "Clear saved images?", "This frees 280 MB. Showing them again needs a connection.", **Cancel** / **Clear Images**).
   Sizes of zero are numbers ("0 bytes" / 「0バイト」), never spelled out ("Zero kB").
   Footer: "Images download again when you need them." / 「必要なときに再ダウンロードされます。」

### 4.13 Support, privacy, licenses

- **Report a Problem**: the existing issue report sheet. Attaching the quarantined favorite payloads, so the person can see them before sending, is the next step for it.
- **Privacy Policy**: a `Link` row with the external-arrow accessory, to `https://cominavi.net/privacy`.
- **Licenses**: first a **Data** / 「データ」 section (`DataSourceNotice`, owner feedback 2026-12-18, W8.5), one `Link` row each with its title, a `.footnote` line that says what comes from it, and an external arrow: **Comike Web Catalog** / 「コミケWebカタログ」 (circles, spaces, cuts and favorites; links to webcatalog.circle.ms), **Comic Market Committee** / 「コミックマーケット準備会」 (the event layer, in ComiNavi's own words, with "Staff directions on the day take priority"; links to comiket.co.jp), **OpenStreetMap** (the base map, © OpenStreetMap contributors under the ODbL, and that ComiNavi's changes are public in its source code; links to openstreetmap.org/copyright). The footer carries the two statements that Circle.ms's developer guideline requires: Comiket and Circle.ms are not responsible for problems in ComiNavi, and the Circle.ms features need the paid Gold plan (research R8 on cominavi/cominavi#109). Then **Open Source** / 「オープンソース」: a `List` of every resolved Swift package plus Lucide, Simple Icons and the Noto Sans map labels, name and license as `LabeledContent`; each pushes its license text in a `ScrollView` with `.textSelection(.enabled)` (audit B13). The list is `ComiNavi/Resources/Licenses.json`, written by `Scripts/generate-licenses.py <SourcePackages>` when packages change.

### 4.14 Needs Your Attention

Push from the attention row. Inline title "Needs Your Attention" / 「対応が必要」 (a word no other screen uses; plan questions are 「選んでください」 and plan changes that did not reach friends are 「共有できなかった変更」). One section per issue; each says what happened, what it affects, and its actions as rows:

| Issue | Text | Actions |
|---|---|---|
| Profile change not sent | "Your new name hasn't been saved to ComiNavi yet." / 「新しい名前がまだComiNaviに保存されていません。」 | **Try Again** / 「もう一度試す」; **Discard Change…** / 「変更を破棄…」 (red; asks in place, §1.7: "Discard your new name?" / 「新しい名前を破棄しますか？」 (for a photo, "Discard your new photo?"), "Your name stays as ComiNavi last saved it." or "Your photo stays as ComiNavi last saved it.", **Cancel** / **Discard Change**). While the session has ended, **Sign In Again** / 「再ログイン」 opens the sign-in sheet in place of Try Again, and signing in sends the change; such a change is listed even offline. |
| Favorite change rejected (quarantined) | "3 favorite changes for C104 couldn't be saved." / 「C104のお気に入りの変更3件を保存できませんでした。」 + the circles' names (up to 3, then "and 2 more"); footer "Report a Problem in Profile sends the details to ComiNavi." | **Discard Changes…** (the service rejected them, and there is no way to resend a quarantined change; asks in place, §1.7: "Discard these favorite changes?", "Your favorites stay as ComiNavi last saved them.") |
| Circle.ms needs sign-in | "Circle.ms asked you to sign in again. Copying favorites is paused." / 「Circle.msの再ログインが必要です。お気に入りのコピーは停止中です。」 | **Sign In Again** (pushes the Circle.ms page) |
| Notifications not allowed while you're in plans: never asked | "Turn on notifications to hear when friends buy your items." / 「通知をオンにすると、友達が買ってくれたときにお知らせが届きます。」 | **Turn On** (asks); **Don't Remind Me** |
| Notifications not allowed while you're in plans: turned off in the Settings app | "Notifications are off, so you won't hear when friends buy your items." / 「通知がオフのため、友達が買ってくれても通知が届きません。」 | **Open Settings**; **Don't Remind Me** |

No raw server messages, JSON or "Affected circles: N" text (audit B6, B7). When the list becomes empty the page shows "All set" / 「問題ありません」, and the root is updated while this page covers it, so the root's attention row is already gone when you go Back and nothing moves after the pop.

---

## 5. Accessibility

- 44 pt minimum targets everywhere; capsules are 34 pt visible inside 44 pt.
- The account row is one element: "Mika. Name, photo and sign-in." with the button trait.
- Trailing values are read with their rows ("Inbox, 3 unread"). Toggles and pickers keep system semantics.
- Account: the avatar reads "Profile photo" with the Change Photo menu next to it; the name counter is read only when it is shown (above 60) or invalid.
- Crop: one adjustable element; the Choose button announces "Uses the photo as shown."
- Find Circles from X: the counters are one element ("1,240 accounts checked, 18 circles found") updated with polite announcements at most every 3 s.
- Dynamic Type, checked from xSmall to accessibility5: the account row's avatar shrinks to 44 pt at accessibility sizes and the title wraps; `LabeledContent` values move under their labels (system behaviour); the search result rows drop the cut thumbnail and keep each X handle on one line; Inbox rows become one column; Delete Account's card rows put their symbol above the text.
- No colour-only meaning: the attention glyph is orange and the row has words; favorite stars have labels.

## 6. Engineering requirements (client)

1. **Injected services.** The Profile stores take protocols (`CominaviProfileServicing`, `ProfileAccountServicing` for sign-out, deletion, Circle.ms copying and the push device, an avatar loader, `ProfileNotificationAuthorizing`, `FollowingImportServicing`) through `AppData`, which hands out the Debug scenario's fakes when a scenario runs; no screen reaches `CominaviServiceClient.shared` (audit J2).
2. **Fixtures.** The Debug scenario layer (`docs/agent-debugging.md`) renders every state offline: `-cominavi-scenario team` (Mika, signed in with a photo, Circle.ms, Apple and Google linked, a stored X result with 12 circles, an inbox with grouped events), `x-import` (a working X search: 40 accounts in three pages), `signed-out`, `-cominavi-scenario-profile offline` for queued changes, and `-cominavi-notifications authorized|denied|not-determined`.
3. **Pending changes** in `CominaviProfileStore`: at most one per kind; replace only a never-sent change; name before photo with the photo's base revision taken from the name's acknowledgement; partial-success reporting (§4.3).
4. **Avatar cache** keyed by the avatar URL or an avatar version, keeping the last image on reload; picked images downsampled with ImageIO before the crop.
5. **Persisted results**: Circle.ms copy result and time, X search state and progress, in stores. The choices kept in UserDefaults (Not a Match, the search last added from, Don't Remind Me, copying to Circle.ms and its last result) are keyed by the storage namespace and the public user ID (`AccountDefaults`): another account on the iPhone never reads them, deleting the account removes them, and they stay through sign-out, as the account's on-device database does.
6. **Badges and routing.** The Profile tab badge is the attention count (built). Still to come with the Shared Plans screens: the notification response handler (`userNotificationCenter(_:didReceive:)`) routing to plan, circle, item, decision or inbox, and the Shared Plans tab badge from unread plan groups.
7. **Files**: one file per screen; `AccountDeletion` and its model in their own files; `AvatarImageProcessor` in one place; delete `ProfileScreen.swift`'s six-type layout and `ProfileEditorScreen.swift`.
8. **Copy**: a profile error type with its own localized strings; every string above added in en, ja, ko, zh-Hans and zh-Hant (`Scripts/check-xcstrings.sh`).

## 7. Server changes

The v1 Profile works without these; each row says what v1 does.

| Change | Why | v1 without it |
|---|---|---|
| A notification level per member and plan (shared plans §10) | A busy plan should be quiet while "bought yours" and decisions still arrive; a client cannot drop pushes without Apple's filtering entitlement. | Notification Settings has the device switch and Event Reminders only. |
| A distinct error code when Circle.ms needs signing in again | The copy status and the attention row should say "Sign In Again" only when that is the fix. The sync's own codes (`invalid_circlems_favorite_sync` 400, `circlems_favorite_sync_unavailable` 404, `circlems_favorite_sync_failed` 502) never say it, and `provider_credential_unavailable` (404) covers both a refused renewal and an unreachable Circle.ms. | "Needs sign-in again" and its attention item wait for that code. `provider_credential_unavailable` shows "Couldn't connect to Circle.ms" with Sign In Again offered, not required (§4.8). The `sign-in` scenario mode stands in for the code until it exists. |
| An error code for an X account that doesn't exist or is private | "@name doesn't exist or is private" is the useful message. | It reads as "The search didn't finish." |
| Re-import the provider avatar on request ("Use Google Photo") | AGENTS lets users go back to provider-supplied avatars; today only first sign-in imports one. | The menu item is hidden. |
| Unlink Circle.ms | People who linked by mistake, or want to switch Circle.ms accounts, have no way out. | The Unlink row is hidden. |
| An account-level "updates from favorite circles" preference | `notificationsEnabled` is stored per favorite, so a global switch cannot be truthful without one. | No switch; favorites keep the server default. |
| Report whether a cancelled X search spends the 6-hour cooldown | The Stop dialog should tell the truth. | Stop says nothing about the cooldown. |

## 8. Decisions

1. **The Profile root is a real inset-grouped `List`.** The owner's dxrating Rule 3: look-alike rows read as "three-tenths like the system". It also fixes the invisible chips, the green "Report an issue" and the misaligned Account rows in one move.
2. **The account is a Settings-style row that pushes Account.** It is the pattern people know from the Settings app and one obvious tap target.
3. **Name and photo are edited in place on Account; there is no Edit Profile sheet.** They are the only things friends see, and Profile → Account → Edit → a sheet with Cancel and Done was four steps for them. The name saves when the field loses focus, which Return also does, or when the page closes; the photo saves when you choose it in the crop.
4. **Name and photo are two pending changes, sent name first, and a sent change is never replaced.** The store has one kind per change, each with its own base revision, so "one save for both" is not possible, and replacing a change whose response was lost would break exactly-once replay.
5. **Sign Out and Delete live in Account, not the root.** The root has no destructive rows, as in Settings.
6. **The photo crop is a `UIScrollView` with a circular mask, fed a downsampled image.** dxrating §12.2 #24; it zooms about the pinch, bounces and decelerates, and the circle shows exactly what other people will see. Full-resolution photos would cost about 190 MB each.
7. **A queued change is never an error.** Offline saves say "Will update when you're online", and a change that only waits for a connection is not an attention item however long it waits. A change that waits for the person to sign in again says "Sign in again to send your changes", because no connection will send it.
8. **The inbox and notification settings are in Profile; plan events badge the Shared Plans tab; the Profile tab's badge is for things that need attention.** AGENTS assigns the inbox to Profile; "Ren bought yours" should lead to the plan in one tap, and a badge should mean one thing.
9. **Notification Settings has a device switch now and a per-plan level when the server stores one.** The device switch uses the existing register and disable endpoints. A per-plan level needs a server preference, because a client cannot drop pushes without Apple's filtering entitlement, so no control is shown for a setting that would not take effect.
10. **There is no favorite-circles notification switch in v1.** The flag lives on each favorite, so a device switch would not cover new favorites or agree across devices; an account-level preference is the fix.
11. **Notification permission is asked in Notification Settings and after joining or creating a plan.** Today only a Toolbox reminder toggle asks, so most people never get plan pushes.
12. **Circle.ms has one page, reached from "Copy Favorites to Circle.ms"; Account shows Circle.ms as a plain sign-in value.** Signing in and copying favorites are different things, and a row titled "Circle.ms — Copying On" did not say what was copied. The page says "ComiNavi always keeps your favorites" as a fact, never a toggle, because AGENTS makes ComiNavi the canonical destination.
13. **The X feature is "Find Circles from X", one page with four states.** You never sign in to X, so "Import from X — @mika_cm" read like a linked account; six names, full-screen heroes and a progress bar against 5,000 were the old confusions.
14. **Matches are reviewed before they become favorites, and existing favorites are never recoloured.** Matching by handle can be wrong; recolouring someone's chosen favorites was a silent overwrite.
15. **The search runs in a store and survives leaving the page.** Leaving no longer silently spends the cooldown on a result nobody sees.
16. **Printable Map and Color Labels stay in Profile's Comiket Tools.** AGENTS places the toolbox in Profile, and the Explore screens are being rewritten for pinch zoom at the same time, so a favorites menu there would land on code that is about to change. They are two rows in a section that already holds the event tools.
17. **Event Reminders have one home, Notification Settings.** Two entry points for one set of toggles was clutter.
18. **The Toolbox hub is flattened into "Comiket Tools" rows in the root.** AGENTS asks for the entry points in Profile; the hub was one more level for four links.
19. **Storage replaces Image cache and includes catalogs, with swipe-to-delete.** Catalogs are the real disk use; deleting is the system gesture, not a tap that opens a destructive dialog.
20. **Sync problems become one attention row with plain actions, named 「対応が必要」.** Raw server messages were engineering surfaces, and plan decisions and unsent plan changes use other words.
21. **Account deletion is one sheet that ends in a hold, with no countdown.** It is explicit (App Review 5.1.1(v)) without 20 seconds of forced waiting, and warns about owned plans before anything can be deleted.
22. **Icon plates are on the root only.** Settings' detail pages are plain rows; plates there were decoration.
23. **A disabled row's reason is in its section footer.** `.disabled` greys the subtitle that holds the reason.
24. **The signed-out avatar is `person.crop.circle.fill`.** A "?" read as an error; Settings uses the person glyph for "Sign in".
25. **These designs use SF Symbols.** They follow Dynamic Type weight and Bold Text and have filled tab variants; the app-wide icon set stays the owner's decision (architecture.md §7 item 1).
26. **Signing in from another tab presents the sign-in sheet.** Switching to Profile and making people find the button again was two steps for one intent.
27. **The Paste control for location links stays in Profile's General section until the Map offers it.** It is an action about a location and belongs in the Map's position menu, but the Map is being rebuilt separately and does not have the item yet; removing it here would leave no way to open a copied link without the clipboard check. It reads "Paste" in the accent colour on a grey capsule: the icon alone on the light lime read as a disabled control, especially as the system dims it while the clipboard holds no text.
28. **The Inbox count is the row's value, not `.badge`.** On iOS 26 a list row's badge drew after the chevron; a `LabeledContent` value sits before it, like Mail's mailbox counts.
29. **The open catalog can't be removed in Storage.** Removing it would pull the database out from under the open map and lists; opening another Comiket first is one step.
30. **A rejected favorite change offers Discard only.** The service has quarantined it and there is no call to send it again; offering Try Again would promise something the app cannot do.
31. **Inbox rows leave the tab for Shared Plans without opening the plan.** Shared Plans has no route to a given plan, circle or decision yet; the arrow still says the tap leaves this tab.
32. **Printable Map and Color Labels open their current screens in v1.** The Profile structure, Account, X search and notifications were the problems people hit; these two screens work, now carry titles that match their rows, and their redesign does not change where they live.
33. **Find Circles from X indexes the catalog once per search.** Matching every page of follows against every circle's links again made a 40-account search take 46 s in a Debug build; one index makes each page a lookup (14 s in Debug, mostly reading the catalog once).
34. **Account deletion does not yet name the plans where your items need a buyer.** The purchase assignments are in each plan's replica, which the deletion sheet does not load; the owned-plans warning, which decides whether a plan ends, is shown.
35. **Automatic copying calls the service's Circle.ms sync; the client-side mirror stays off.** The backend is the sole rotation authority for the Circle.ms refresh credential and iOS must not use the same token family (AGENTS), while the client mirror calls Circle.ms with a token on the device. Calling the same one-shot sync as Copy Now after each sent favorite change gives the same result without that, and a quiet period and spacing keep a burst of edits to one call.
36. **Needs Your Attention lists what needs fixing, not choices, and the tab's badge counts the same items.** Switching notifications off for this iPhone in Notification Settings is a deliberate choice: a warning row for it read as a fault, and when only the badge left it out, the root and the tab disagreed about whether anything was wrong. Notification Settings' own row already says "Off". Never-asked and Settings-denied permission, which the person may not know about, are listed.
37. **The Name row is the label and a one-line field side by side at every length.** `LabeledContent` stacked the label over the field once the text outgrew the row, so the row changed shape while typing. Only accessibility sizes stack it, independent of the text. The footer keeps the message and the counter on one line.
38. **The Profile root loads the account once per account.** Its tasks ran on every pop back from a pushed page, refetching the profile, plans and notifications and walking the disk. Pull to refresh and returning to the app load again; Storage is measured again when its page closes.
39. **The name is saved when the field loses focus and when Account closes, once per edit, and Return on a name that is too long takes the focus back.** SwiftUI ends editing on Return before `onSubmit` runs and has no way to refuse it, so Return saves through the focus change rather than `onSubmit`. Back or another tab removes the page without a focus change reaching it, and Back is how most people stop editing, so closing the page saves too. The editor remembers whether the person typed since the last save, so the two paths never send one name twice. Taking the focus back on Return keeps the text and the keyboard so the person can shorten it.
40. **An unsent profile change offers Sign In Again while the session has ended.** Nothing is sent without a session, so Try Again would do nothing. The sign-in screen covers the app in that state except in demo data, where the page can be reached.
41. **Separators come from the string catalog, and a line that doesn't fit stacks its parts.** A hard-coded " · " put a Western dot in Japanese lines that use 「・」 elsewhere in Profile, and wrapping left a dot at a line end. The parts are short text, so `ViewThatFits` measures both layouts at no cost.
42. **Sign-in rows and root rows choose their layout from the text size, not from what fits.** `LabeledContent` stacked only the sign-in rows whose address was too long, so at xxxLarge one row was stacked and two were not; and a `Label` at accessibility sizes wrapped the title under its icon and indented a subtitle it then cut at two lines. A fixed rule per size keeps rows in one section alike.
43. **A failure says what did not happen instead of passing the error's text through.** Server messages are English engineering text and system errors name frameworks; Sign Out, Delete Account, Circle.ms linking, turning notifications off and discarding changes each have a sentence of their own, and being offline is said the same way everywhere.

44. **The Inbox's Unread filter keeps what was unread during the visit.** Groups are marked read as soon as the Inbox opens (decision 83), so filtering on what is unread now would empty the list. The same snapshot keeps the dots of this visit.

45. **The account's choices on this iPhone are kept per account and removed with it, but not on sign-out.** Keyed only by Comiket, the circles one account marked Not a Match were hidden from a second account's results, and a deleted account left them behind. They describe results in the account's own database, which sign-out keeps; removing them on sign-out alone would bring back matches the person had already rejected when they sign in again.

46. **Notices and Event Reminders say nothing for a Comiket that is over.** "Notices for C104 appear here when they're published" read as if C104 were still ahead when a past catalog was open. The catalog's own days decide it, in Tokyo time; a Comiket without known days keeps the waiting rows.

47. **A refused Circle.ms connection offers Sign In Again without calling it required.** With today's service no copy failure can be read as "Circle.ms needs signing in", so a person whose Circle.ms session had expired saw only "Try again later" forever. `provider_credential_unavailable` is the closest signal, but the service also sends it when Circle.ms is unreachable, so the page offers signing in and keeps copying automatically instead of pausing and raising an attention item.

48. **Signed in, the Favorites rows have their status line from the first frame.** The catalog opens and the stored search is read after the root appears, so the rows first had no status line and gained one a moment later, moving everything below; at accessibility sizes a row prefetched off screen in that state stayed out of the accessibility tree once drawn. A blank line until the value is known keeps the row's shape and its views the same throughout.

49. **After Add, Undo takes the Add capsule's place.** A text link under the headline was a 41 × 20 pt target for taking back up to hundreds of favorites. The capsule is where the thumb just was, 50 pt tall, and turns back into Add after undoing, so the two actions share one place.

50. **A copy failure is an orange warning glyph beside a primary headline, with its reason under it in secondary text and the time in a smaller line.** Right-aligned prose had a ragged left edge, and a red reason beside an orange status showed one retryable failure in two colours. The glyph and the header's picture carry the colour once; the words are plain text from the leading edge. Orange words on the white card measured about 2.2:1, the hardest line on the page to read, and it was the most important one.

51. **Never-asked notifications are an offer, not a fault.** "Notifications are off" for someone who was never asked read as if something had broken; "Turn on notifications to hear when friends buy your items" says the same thing as an invitation. Denied keeps "are off", because the person switched them off in Settings and the fix is there.

52. **A disabled bar capsule's label is the primary label at 60% in light and 85% in dark, and the cooldown's end time is never only inside it.** The near-black label is for the lime fill; on the grey of a disabled `.glassProminent` capsule in dark mode it measured about 2.1:1, and that capsule was the only place the cooldown's end time appeared. The system's secondary label measured about 3:1 on the same grey, too faint for "Select circles to add", which is an instruction. The glass lightens over list rows (to about #636365 in dark), so these are the least that reach 4.5:1 on every grey it takes; more would make the light capsule read as enabled. The capsule keeps its usual title; the time is in the More menu's subtitles, and in the issue row in primary text after a refused search, the only way to the start page while the cooldown runs.

53. **The X username field has no text content type.** `.username` brought up the Passwords AutoFill bar, which made a search of any public account look like signing in to X, the opposite of what the page says. Handles are ASCII, so the field asks for an ASCII keyboard and a Japanese keyboard never has to be switched away from.

54. **Delete Account waits until the owned plans are checked.** The warning that a plan will end for five other people decides whether to go on; when it arrived after the plan list and one member request per plan, a person on a slow network could confirm before it appeared. The section holds its place with a spinner, the delete control is off until the check ends and its caption says why, and the member lists load side by side so the wait is about one request.

55. **Nothing moves under the finger: the status card keeps the height of its tallest state, and Copy Now keeps one width and one place.** The card's words run from 2 lines (copying) to 5 (a refused connection); a card that fit them moved Copy Now 20 pt the moment it was tapped and the switch 17 pt under the finger, and Sign In Again beside Copy Now halved its width, so a second tap at the same point landed in the gap between them. Every state the card can show is drawn hidden behind the current one, so the card takes the tallest height and the current words sit in its middle; in English that costs about one line of space in the common states. The refused-connection line is short, "Try Copy Now later. If this keeps happening, sign in again.", because the headline already says the connection failed and the tallest state sets the height of every state. Copy Now is turned off with a spinner while a copy runs instead of disappearing; Sign In Again takes its place when it is the only action, and is a text button under it when it is only offered. At accessibility sizes the card fits its words, because the tallest state there is half a screen taller than the others, and the page scrolls by the change instead while the buttons are on screen. `CirclemsPageUITests` checks the frames.

56. **Change Account… is off during the cooldown.** It opened a form whose only action was disabled, with Back and Cancel side by side; another account can't be searched until the wait ends either, so the menu says when, as Search Again does.

57. **The Storage legend has a colour key per part.** Coloured segments with a legend in plain words told the parts apart by colour alone; a dot before each part pairs each colour with its words, as the iPhone Storage page does.

58. **The sign-in sheet closes with the round "x" at the top trailing edge, the same way from Profile and from a circle page.** It has no fields, only sign-in buttons, so closing it throws nothing away, and a sheet that confirms nothing closes with `SheetCloseButton` (docs/design-system.md, Sheet toolbars). Profile had a "Cancel" pill at the leading edge and a circle page's Plan with Friends had no close at all, only a swipe.

59. **Copy Favorites to Circle.ms is a page of its own design, not a settings list.** On TestFlight it was two sections of `LabeledContent` rows and a footer: it never said what copying does, and its state was split across "Status — Connected", a switch and "Last copied" rows, so whether copying worked had to be pieced together. The owner judged it ugly and asked for custom design where system rows do not fit. The page now leads with what the feature does, puts whether it works in one headline with the action that fixes it, and lists the facts people ask before turning it on. It uses the design system's cards, buttons, spacing and type, so it belongs to the app rather than to a parallel style; the switch stays the system switch, because a switch is the control people know for "on or off".

60. **The status card's words come from one value, `CirclemsPageStatus`.** Seven states (on, off, a copy running, a refused connection, a sign-in request, another failure, before the first copy) decide the headline, the lines, the colour and which buttons show. A value built from the copy store has a unit test per state, and the view only draws it.

61. **Sign In Again is the one lime button only when Circle.ms asked for it.** Then no copy can finish, so Copy Now is hidden and signing in is the way forward. After a refused connection the service cannot yet say whether signing in will help (decision 47), so Sign In Again is a text button under Copy Now.

62. **The header's picture is decorative, and at accessibility sizes the header gives way to the status.** The picture shows the same state as the status card with a line and a badge between ComiNavi and Circle.ms, which reads at a glance; VoiceOver reads the card's words instead. At accessibility sizes the tiles would squeeze the line to nothing, and the large title with its sentence filled the whole first screen, putting the status card at its bottom edge and Copy Now two screens down. There the bar always shows the title, the header's title and picture leave, and the sentence stays only before linking, where there is no status yet and it is the explanation. The header's title is hidden from VoiceOver at every size, because the bar's title is a heading even while it is drawn clear, and the page's name was read twice.

63. **The scenario can make every copy fail as a sign-in request or offline.** `-cominavi-scenario-circlems sign-in|offline` joins `refused`, so every state of the page can be reached, seen and tested without a Circle.ms account. A scenario copy takes 2 s, long enough to see the copying state.

64. **The Circle.ms tile is the service's name on a tinted plate.** A generic globe read as "the web", not Circle.ms, and the service's logo is not ours to use. "C.ms" in heavy rounded letters on an accent tint names it, and sits beside ComiNavi's own logo as a pair. The fact that nothing on Circle.ms is deleted uses `checkmark.shield`, which says "kept safe"; the turning arrows said "syncing".

65. **The result of a tap is brought on screen; the buttons stay still only while the copy runs.** At accessibility sizes the status card fills the first screen, so a person scrolls down to Copy Now and taps it with the headline a screen above. Keeping the buttons under the finger (decision 55) then meant a failed copy changed nothing in sight except Copy Now turning back on, and its reason and the way to fix it stayed off screen. A line repeating the result under Copy Now would say everything twice and would itself need room at AX5, so the page scrolls to the card instead, once the result is in: while the copy runs, Copy Now with its spinner is the feedback and stays where it was tapped. The page moves only when the card or the buttons are on screen, so a copy that ends in the background never pulls away a person reading the facts. A failed link is the same case: the Link button in the bottom bar can be tapped from the bottom of the page, and its banner is under the header, so the page scrolls to the banner. VoiceOver hears the result as an announcement, because its focus stays on the button.

66. **No Profile confirmation is a system alert or confirmation dialog.** The owner judges Profile against first-party apps and found its stock dialogs out of place: on iOS 26 a confirmation dialog is a popover whose arrow points at whatever view holds it, its text is small and grey, and it covers the page it asks about. Each confirmation is now chosen by what the action costs and where it was asked: in place for a small step on one page, a sheet for the step that ends the session, Undo for a step that can be taken back.

67. **Sign Out asks in a small sheet sized to its content, and signs out there.** It is the one Profile step whose effect reaches past the page: it ends the session, removes the copies on this iPhone, and loses unsent changes, three things a one-line dialog message ran together. A sheet has room to say each on its own line with a glyph and to show who is signed in, the way first-party apps confirm signing out of an account; sized to its content it stays a question, not a page. The progress and a failure show on the button that was tapped, so the person never has to look back at the Account row to learn whether it worked. Sign out can't be undone without signing in again, so Undo was not an option.

68. **Remove Photo asks in place and shows the initial first.** What friends will see is the whole consequence, so the avatar shows it while the question is open, and Cancel puts the photo back. A sheet would have hidden the avatar the question is about. Undo was rejected: removing sends a change to the service at once, and taking it back would upload the old photo again as a new one.

69. **Discarding unsent or rejected changes, removing a catalog and clearing images ask in place.** Each affects only what its section describes and fits in a sentence, so the question takes the row's place: the answer is under the finger, the section's text stays visible above it, and nothing covers the page. None of them can be undone: a discarded change is gone from the queue, and catalogs and images have to be downloaded again, which matters at the venue, where the network is poor. The catalog's question names the space it frees, since that is why someone removes one.

70. **Clear Results is undone, not asked.** It forgets a list on this iPhone and never touches favorites, so asking first protected little, while a mistaken clear threw away a search that can only be repeated after the 6-hour wait. Undo keeps the cleared results in memory until the page closes or a new search starts, which matches Undo after Add on the same page. The menu item lost its ellipsis because it no longer asks anything.

71. **The inline question's Cancel is a tertiary fill.** The secondary button's fill is the row's own colour, so inside a list row it was only a hairline; `.insetAction` draws Cancel on the tertiary fill that inset tiles use, and the red action keeps its pale red fill, so the two read as a pair of equal choices as in an alert.

72. **The Sign Out sheet holds what it showed until it is off screen.** Signing out clears the profile store before the sheet closes, so a sheet that read the store live slid away with a blank avatar, no "Signed in as" line and an enabled Sign Out button, which looked as if signing out had failed and could be tapped again. The sheet captures its header and unsent count when Sign Out is tapped and stays on "Signing Out…" after success; it lets go of them only when signing out fails, since the session and its profile are then still there.

73. **The cleared-results Undo goes under the text at accessibility sizes.** Undo keeps its word on one line, so beside the text at the largest sizes it left the sentence a column about 150 pt wide, one word per line and "favorites" hyphenated, taller than the screen. Under the text, leading-aligned, the sentence takes the full width, as buttons do in `AdaptiveButtonRow` and as first-party rows stack at these sizes.

74. **Delete Account is a designed page, not an inset-grouped list.** Small grey section headers over plain text rows made a page to be read look like settings to change: nothing said which rows could be tapped, and the one decision was a red row among them. The owner judged it unreadable on a real iPhone. A large title, headings in sentence case, cards whose rows each carry a glyph and a line of meaning, and one control at the bottom read top to bottom like the first-party pages that explain a step before it (Erase iPhone). The sheet itself stays the system's.

75. **Deleting is confirmed by holding the control for 1.5 s, not by an alert.** An alert over the sheet repeated the title the page had just shown, covered the list of what goes, and took the same tap as everything else, so the decision felt like another dialog to dismiss. Holding a capsule that visibly fills is one deliberate act on the page that explains it; a tap or a brush never deletes, and letting go early says to keep holding in the caption, so nobody is left guessing why nothing happened. 1.5 s is long enough not to happen by accident and short enough not to feel like the countdowns this flow replaced. VoiceOver activates it at once, because a VoiceOver double-tap is already deliberate and a timed hold is hard to perform with it.

76. **Try Again after a failed deletion is a plain tap.** The deletion request is stored before it is sent and the app sends it again by itself, so the decision has been made; asking for a second hold would confirm it twice.

77. **The plans card comes first and always says what happens to plans other people are in.** It is the one consequence that reaches other people, so it sits under the title, where it is on screen with the delete control; below the list of what's deleted it was under the bottom bar until the person scrolled. A section that appeared only when a plan would end left the person to infer from its absence that none would; a green line saying no plan ends for anyone else answers it. When the plans could not be read at all, the card says that owned plans end for everyone in them instead of claiming that none do.

78. **Only a plan list fetched for the check can say that no plan ends.** The deletion request is kept and sent again by itself, so a person told offline that no plan ends would still end Day 1 West for five friends later. The plan refresh keeps the cache when a fetch fails and does nothing when another refresh is under way, so an empty cache (a new install, or a first fetch still running from the Shared Plans tab) read as "no plans". The check therefore waits for a refresh already under way, runs its own, and treats any failure as "couldn't check"; the same goes for each owned plan's members, since a cached member list can predate the friends who joined. A stale cache is not shown in place of the server's list, because naming some plans would read as naming all of them.

79. **The delete bar stops growing at the second accessibility text size and sits on an opaque backing that fades in above it.** At the largest size the capsule and its two-line caption took 40% of the screen, which left half of it for the page the control confirms, and a scroll that began on the capsule started the hold instead. The bar's text is still large at that cap. On iOS 26 the soft bottom edge let blurred card text show behind the caption, which looked unfinished next to first-party sheets, and even the hard edge let faint shapes through, so the bar is backed with the page's own background. A backing with a straight top edge sliced the last visible card row through its glyphs just above the capsule, which read as a clipping bug; a fade from clear lets the cards dissolve into the page before the control, and 8 pt of plain page under the fade keeps half-faded text from touching the capsule. The fade is about one line of body text tall and scales with the page's text, not the bar's: a fixed 24 pt is one line at the default size but less than half a line at the largest, where the last row was still cut through its letters. The bar's own text stops at accessibility2, so the fade's size is read from the page, outside the bar. The page's bottom padding is the backing's full reach, so the last card still scrolls fully clear of it.

80. **Delete Account closes with the round "x" at the leading edge, not the trailing one.** A sheet that confirms nothing closes at the trailing edge; this one is a task whose confirm is the hold at the bottom, and Apple's sheet guidance puts a task sheet's Cancel, or the Close that replaces it, at the leading edge of the top bar, where Calendar's New Event and Mail's compose put their "x" on iOS 26 and later. The guidance reads: "In iOS and iPadOS, for sheets with a single view, the Cancel button belongs on the leading edge of the top toolbar." Closing here means deciding not to delete, so the "x" stays in that place, apart from the decision, and the trailing edge stays empty: the decision is never in the bar, because a destructive step that can't be undone is not a bar button a stray tap can reach. It is `SheetCloseButton(fallback: .cancel)` (`DesignSystem/SheetCloseButton.swift`, which states the rule: a sheet that confirms nothing closes at the trailing edge, a sheet that confirms something closes at the leading one), the same control as every other sheet, neutral rather than red, and "Cancel" before iOS 26, where bars had no close button.

81. **At accessibility text sizes Delete Account's rows put the symbol above the text.** The symbol column scales with the text, and at the largest size it took about a third of the card, so Japanese wrapped at four or five characters a line. With the symbol on its own line above, as Settings lays out its rows at these sizes, the text gets the card's full width; the separators then start at the card's padding, under the symbol and the text alike. The "Checking your plans…" row puts its spinner above the text the same way.

82. **Once Delete Account's title has scrolled away, the top bar is backed with the page and the cards fade out under it.** The system's hard top edge on iOS 26 and later still blurs what passes under it, so card text stayed readable behind the inline title and the close button, and at the largest text sizes it showed as big ghosted letters. Backed with the page's own background and a fade of one scaled body line under it, the top bar ends the page the same way the delete bar does, and nothing competes with the title or the close. At the top of the page the bar stays clear, with the system's soft edge, so the sheet shows no slab over nothing.

83. **Opening the Inbox clears its unread count at once.** A group was marked read after a second on screen, so on a real iPhone the dots and the Profile count went away about a second after the Inbox opened, which the owner read as lag (feedback 2026-12-18, W7.10: "you open it and it should clear at once"). Every loaded group is now marked read when the Inbox opens, as Mail clears a mailbox's count when it is opened. The dots of this visit stay, from the snapshot of decision 44, so the person can still see which rows are new.

84. **Find Circles from X shows its next steps on the page, not in a menu.** The ••• menu held Search Again, Change Account… and Clear Results, and on an empty result the owner found no way on (feedback 2026-12-18, W8.10: "don't put it in the ••• menu, nobody finds it there"). The two next steps are chips under the summary, where the eye already is; Clear Results, the rare and destructive one, is the last row of the page. The searching state and the empty result are designed cards (W8.8), in the direction of W8.6: Profile uses its own components where a stock list row only states a value.

85. **The tools of the day are cards on the Profile root.** The owner saw a Settings list where the Profile tab should help on the day (feedback 2026-12-18, W8.6). The checklist's progress, and the three pages people open in the hall, are cards a thumb finds without reading a list; the rows that change a setting stay rows.

## 9. Open questions

- Whether cancelling an X search mid-stream advances the server's 6-hour cooldown is unknown (only failed requests are documented as not advancing it).
- The provider-avatar re-import and Circle.ms unlink endpoints do not exist as far as the client code shows; whether the server has internal equivalents is unknown.
- What a favorite circle's notification contains in practice (which crawler state changes are `notifiable`) decides the wording of the account-level preference when it exists.
- Where the edition data (dates, notices, reminders) for each Comiket will come from, the catalog or the service, is not decided.
