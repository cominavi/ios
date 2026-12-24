# Shared Plans v2

Design for the Shared Plans tab of ComiNavi iOS (iPhone and iPad, iOS 18+, Liquid Glass on iOS 26 and later). It replaces every screen under `ComiNavi/Features/SharedPlans/*Screen*.swift` and `*Presentation.swift`. It keeps the Automerge document schema, the operation allowlist, the REST endpoints and the document validator unchanged. It needs five server changes to membership and notification delivery, listed in §10; nothing in the document format changes.

The sample data throughout is the plan "Summer run" (夏コミ買い出し) for C104 with six people: Mika (you, owner), Aoi, Ren, Hina, Sora and Yuki.

References used below:

- `store` = `ComiNavi/Features/SharedPlans/SharedPlanStore.swift`; `document` = `SharedPlanDocument.swift` in the same folder; `server` = `/Users/galvin/repos/cominavi/server/src/lib/server/plan-document.ts`.
- `AGENTS` = `/Users/galvin/repos/cominavi/AGENTS.md`; `dx` = `/Users/galvin/repos/gekichumai/dxrating-ios/docs/design-system.md` (its §12.2 rules are binding here).

---

## 1. The job

A group of two to eight friends goes to one Comiket. Each wants things from particular circles. Nobody can reach every circle, popular items sell out in minutes, and many circles sell one copy per person. The group splits the buying so that each person's want is bought once, by someone who reaches the circle, and settles money afterwards. On the day it is live: when I stand at a circle I want to see what the group wants there, tick what I bought, and have everyone know at once.

The questions the tab answers, most important first on the day:

1. **What am I buying, where, in what order?** My items, by circle, in walking order, and the next circle at my thumb.
2. **What does nobody buy yet?** Wants with no buyer, each one tap from "I'll Buy".
3. **I'm at this circle. What does the group want here?** Everything wanted here, by whom, how many, who is buying it, and one tick per item to record what I bought.
4. **Did my things get bought?** My wants and their state.
5. **What changed?** "Ren bought 新刊セット ×3 at QP:flapper (1 for you)", as one notification, not six.
6. **Afterwards: who owes whom?**

Before the event the jobs are: add what I want (from the catalog or from inside the plan), see what friends want, say "me too", and volunteer to buy things on my route.

## 2. Words

The UI never says request, requester, assign, allocation, purchase need, fulfil, presence, parent, root, operation, conflict or sync.

| Concept | English | Japanese | Notes |
|---|---|---|---|
| The tab | Shared Plans | 共有プラン | Unchanged tab name (AGENTS "iOS navigation"). |
| A plan | plan | プラン | "Shared plan" only on first mention in onboarding copy. |
| A circle in the plan | circle | サークル | The physical booth. The UI says circle everywhere, as the rest of the app does. |
| A thing to buy | item | アイテム | One item = the wants with the same name (and price, §3.1) at one circle. |
| Wanting | wants, Wanted by | 欲しい、欲しい人 | "Ren ×2" means Ren wants two. "×1" is never shown. |
| Buying for the group | buying | 買う予定 | "Ren is buying" / 「Renが買う予定」. A status line never reads the same as the 「自分が買う」 button. |
| Done | bought | 買えた | "Bought by Ren" / 「Renが買えた」. |
| Nobody buying | no buyer yet | 買う人未定 | "No buyer yet" / 「買う人未定」, with the count when several copies are wanted (§3.3). 「募集中」 read as "recruiting" and said nothing about how many (owner feedback 2026-12-18). |
| Unavailable | sold out | 完売 | Per item, or for the whole circle. |
| Me | You | 自分 | "You're buying" / 「自分が買う予定」; chips read "You" / 「自分」. |
| A disagreement to settle | decide | 決める | Only for plan disagreements. Changes that did not reach friends are 「共有できなかった変更」 and the Profile attention page is 「対応が必要」, so the three never share a word. |

English buttons and menu items use Title Case ("I'll Buy", "Mark as Bought"). Status lines, footers and body text use sentence case. Japanese uses plain forms without honorifics and says 自分 for the person holding the phone everywhere; names appear exactly as members set them.

### 2.1 The verbs

Every verb is a labelled control where the information is. Faces in rows never do anything when tapped.

| Verb | English | Japanese | Where it appears | What it writes (§3.4) |
|---|---|---|---|---|
| Want it too | Me Too | 自分も欲しい | Trailing on the "Wanted by" line of an item row when you are not a wanter; "I Want This Too" in the item sheet | One `need.create` for you. |
| Volunteer | I'll Buy | 自分が買う | Trailing on the status line when a want has no buyer; item sheet bottom | Your allocation on every want that has no buyer. |
| Bought | the tick; "Mark as Bought" | 買えた | Leading tick on every item row; item sheet bottom | Bought counts, filling your own wants first (§3.4). |
| Unavailable | Sold Out | 完売 | Item sheet; trailing swipe; context menu. "Everything Here Sold Out" in the circle menu | One `circle.communication.set` (§3.5). |

Secondary actions, all in the item sheet or the circle menu: Put on Aoi's List / 「Aoiの買う物にする」, Buy It Instead / 「代わりに自分が買う」, Stop Buying / 「買うのをやめる」, Correct Bought Count / 「買えた数を直す」, Add Price / 「価格を入力」, Available Again / 「完売を取り消す」, I Can't Get My Items Here / 「ここでは買えない」.

Every verb shows an Undo toast ("Marked 新刊セット bought · Undo" / 「新刊セットを買えたにしました・取り消す」) and registers the same undo with the window's `UndoManager`, so shake-to-undo and the three-finger gesture work. The toast stays 5 seconds, and until dismissed while VoiceOver or Switch Control is running. Undo rules are in §3.4.

---

## 3. The client model

Everything in this section is derived on the client from the current document and the member list. Nothing here changes the Automerge schema or the validator.

### 3.1 Items are groups of wants

The document stores one need per requester (`SharedPlanPurchaseNeed`: `requesterUserID`, `itemName`, `unitPrice`, `wantedQuantity`, `buyerAllocations`, `fulfilledQuantity`). In the UI a need is a **want**. The UI groups the active wants of one circle into **items**.

**Item key** (exact; every app version computes the same key, locked by the test vectors in `SharedPlanItemKeyTests`):

1. Unicode NFKC (folds full-width Latin and half-width kana).
2. Remove every character with the Unicode `White_Space` property.
3. Unicode default lowercase mapping, locale-independent (Swift `lowercased()`).
4. NFC.

Vectors include: 「新刊 セット」 and 「新刊セット」 → 「新刊セット」; 「ＮＥＷ　Book」 → 「newbook」; 「ｱｸｽﾀ」 → 「アクスタ」; 「あくすた」 stays 「あくすた」.

**Grouping**: wants with the same key form one item, except that when two or more distinct non-nil prices appear under one key, each distinct price is its own item ("新刊 · ¥500" and "新刊 · ¥1,000"), labelled with its price. Wants with no price join the item that holds the oldest want under that key. Different prices are the strongest sign of two different things, and a duplicated row is less harmful than one person buying two copies of the wrong book.

- **Name shown** = the name of the oldest want (by its root operation order), with full-width ASCII (U+FF01–FF5E, U+3000) folded to half-width for display only, as circle names are (§5.2.6).
- **Price shown** = the item's price paid when someone recorded one (§3.5), otherwise the one non-nil price of its wants, otherwise nothing.
- **Item hash** = the first 12 hex characters of SHA-256 over the UTF-8 item key, with `"\u{1F}"` and the price in yen appended for a price-split item. It names the item in communication keys (§3.5). An item that later splits or merges by price leaves its sold-out and price-paid marks under the old hash, where no row reads them.
- A person with two wants under one item (added twice) is shown once with the quantities summed; actions apply to their wants oldest first.

"Me Too" copies the exact name and price of the item, so the group holds. The Add an Item sheet lists similar items at that circle while you type (§5.9).

**Order inside a circle**: items in the order they were first wanted; an item whose name loosely matches an earlier item's (§5.9) sits directly after it, so near-duplicates are side by side.

### 3.2 Wants and buyers

In the UI **each want has one buyer**. "I'll Buy" claims whole wants, and a want is moved to another person only by an explicit action that names both people. A buyer per want is what per-person limits need (「お一人様1部」: Aoi's and Ren's copies need two different buyers), and it keeps every status sentence about people, never about partial quantities. The data allows a want to be split across buyers (AGENTS). A split arises in the UI only when a want grows (Aoi raises 1 to 2 while Ren is buying 1) and someone else takes the rest; the item sheet shows that want with both names.

For a want `n`:

| Quantity | Definition |
|---|---|
| wanted(n) | `wantedQuantity`. A want with 0 is ignored by every count, status and lens. |
| active buyers(n) | Members in `buyerAllocations` with a positive value **who are active members of the plan**. A removed or deleted member's allocation counts for nothing; the server would reject any write to it anyway (`validateOperationMemberReferences`, `server` L1270-1287). |
| claimed(n) | Σ allocations of active buyers. |
| bought(n) | `fulfilledQuantity`. |
| unclaimed(n) | max(0, wanted − max(claimed, bought)). The want **needs a buyer** when this is above 0. |
| over-claimed(n) | claimed > wanted with two or more active buyers. This is a decision (§3.6), never a silent sum. |

**Attribution of bought copies** comes from the operation ledger, which the client already keeps for conflicts: every `need.fulfilled_quantity` operation has an actor, and its change is the difference from the previous assignment on the same path. A buyer's bought part is the sum of the changes they wrote, capped at their claim. Changes written by someone who is not a buyer of that want (Correct Bought Count) fill the buyers in the order their allocations first became positive, and a correction downward takes back from the newest claim first. So when Ren and Hina each buy one of Aoi's two, each tick is theirs. Attribution is **unclear** only when the ledger cannot place a copy: two buyers with unbought parts and an unplaced correction, or two ticks written at the same moment (which is also a decision, §3.6). Then the want shows "Ren, Hina — check with each other" in the item sheet, and the tick asks before recording on it.

For an item: wanted = Σ wanted(n); bought = Σ min(bought(n), wanted(n)); buyers = the union of active buyers; wants needing a buyer = those with unclaimed > 0.

### 3.3 Item status

The status line is the last line of every item row. It starts with a glyph, never a face, and always has words. Rules are evaluated top to bottom; the first match wins.

| # | Condition | Glyph | English | Japanese |
|---|---|---|---|---|
| 1 | A decision is open on any want of the item (§3.6) | `exclamationmark.triangle.fill` (orange) | What there is to decide, never only "Needs a decision": Ren and Hina both buying / 3 people buying the same copy / Bought count differs / Wanted count differs / Unclear if Ren is buying / Sold out? Answers differ / Price differs / Added twice / Details differ | RenとHinaが重複 / 3人が重複 / 買えた数が食い違い / 欲しい数が食い違い / Renが買うか食い違い / 完売かどうか食い違い / 値段が食い違い / 2回追加された / 内容が食い違い |
| 2 | The item or the whole circle is sold out, and bought < wanted | `xmark.circle` | Sold out · Hina; with a partial: Sold out · 1 of 3 bought; whole circle: Sold out (whole circle) · Hina | 完売・Hina / 完売・3個中1個買えた / 全部完売・Hina |
| 3 | bought ≥ wanted | `checkmark.circle.fill` (accent text colour) | Bought by Ren / Bought by Ren and Hina / Bought by you / All bought (3 or more buyers) | Renが買えた / RenとHinaが買えた / 自分が買えた / 全部買えた |
| 4 | Every want has a buyer | `bag` | Names only the buyers who still have copies to buy (every buyer while attribution is unclear, §3.2): Ren is buying / You're buying / Ren and Hina are buying / 3 people are buying; while nothing is bought, one buyer of 2 or more: Ren is buying both, Ren is buying all 3; then " · 3 of 4 bought" when some are bought, so "Sora is buying · 3 of 4 bought" once the others are done | Renが買う / 自分が買う / RenとHinaが買う / 3人が買う / Renが2個とも買う / 「・4個中3個買えた」 |
| 5 | Otherwise | `circle.dashed` | No buyer yet (one copy wanted) / No buyer yet for all 4 / No buyer yet for 1 of 4; a removed buyer: Needs a buyer (Aoi left) | 買う人未定 / 4つとも買う人未定 / 4つ中1つ買う人未定 / 買う人未定（Aoiが退出） |

When the whole circle is sold out (§3.5), rule 2 applies to every item not fully bought, and Me Too and I'll Buy are hidden on those rows.

Your own Person page ("Your wants", §5.13) writes the line from your side: "Ren is buying yours" / 「Renが買ってくれる」, "Ren bought yours" / 「Renが買ってくれた」, "Nobody's buying yours yet" / 「自分の分は買う人未定」.

Status lengths are checked at 375 and 402 pt in English and Japanese at the default text size (§6). The line is one line with tail truncation; the full sentence is in the VoiceOver label and the item sheet.

### 3.4 What each action writes, exactly

All writes are local first: they commit to the local document and update the UI in the same frame, online or offline (§8.1). An action that touches several wants is a **batch**: the store validates every operation of the batch first (circle active and not being combined, every named buyer other than you an active member, the circle's communication budget, and the remaining local edit budget against the batch size), then commits one Automerge change per operation, as the server requires, and flushes them in one sync round (§9.3). If an operation still fails, the batch stops, the toast names the items that were not recorded, and Undo covers exactly the committed operations.

Actor `a` throughout. Store methods: `createPurchaseNeed` (store L1805), `deletePurchaseNeed` (L1819), `setWantedQuantity` (L1833), `setBuyerAllocation` (L1848), `setFulfilledQuantity` (L1870), `setCommunication` (L1885).

**Me Too**: `createPurchaseNeed(requester: a, itemName: shownName, unitPrice: itemPrice, wantedQuantity: 1)`.

**Change my quantity** to `q` (your own want, the stepper in the item sheet): the stepper's minimum is bought(n). `setWantedQuantity(q)`. If `q` is below claimed(n), the same batch lowers the buyers' allocations, newest claim first, never below what each has bought; the stepper first asks "Ren is buying 2. Change to 1? Ren will see the change." / 「Renが2個買う予定です。1個に変更しますか？Renに通知されます。」

**Remove My Want** (your own want): `deletePurchaseNeed`. Not offered when bought(n) > 0; the want's own row already says who bought it ("Bought by Ren"). Confirmation when someone is buying it: "Ren is buying this for you. Remove it anyway? Ren will see that you don't need it." / 「Renが買う予定です。それでも削除しますか？Renに通知されます。」

**I'll Buy**: for each want with unclaimed(n) > 0, oldest first: `setBuyerAllocation(buyer: a, quantity: allocation(n, a) + unclaimed(n))`. Hidden when the item or circle is sold out.

**Put on Aoi's List** (buyer `b`, an active member other than `a`): the same writes with buyer `b`. Aoi's errand row shows "added by Mika" (from the ledger) and Aoi gets the event.

**Buy It Instead** (item sheet; confirmation "Ren is buying this. Buy it instead? Ren will see the change." / 「Renが買う予定です。代わりに自分が買いますか？Renに通知されます。」): for each want where another active buyer has an unbought part: lower that buyer's allocation to the part they have bought, and raise yours by the difference.

**Stop Buying**: for each want where you have an allocation, set it to the part you have bought. Your remaining wants go back to "needs a buyer". No confirmation; Undo.

**I Can't Get My Items Here** (circle menu): Stop Buying for every item at the circle, as one batch.

**Bought** (the tick, or "Mark as Bought"). Your part of the item, `p` = your unbought claimed copies + the unclaimed copies.

- The tick asks at most one alert. A confirmation and the count are the same alert, never two in a row.
- `p` = 0 and someone else is buying: `p` = their unbought copies, and the writes below take their claim over. For one copy: "Ren is buying this. Mark it bought by you?" / 「Renが買う予定です。自分が買えたことにしますか？」 with **Bought by Me** / 「自分が買えた」. For 2 or more: "Ren is buying this. How many did you buy?" / 「Renが買う予定です。自分は何個買えた？」 with the counts below.
- A want with unclear attribution (§3.2): the same alert naming both buyers, "Ren and Hina both recorded copies of this. How many more did you buy?" / 「RenとHinaが両方とも買えた記録をつけています。自分はあと何個買えた？」 (for one copy, "Mark more bought by you?" with **Bought by Me**).
- `p` ≥ 2, your own part: "How many did you buy?" / 「何個買えた？」 with the item name under it.
- The counts: "All 3" / 「3個とも」, "2", "1", every count up to 4. Above 4 copies the alert has a number field with "All 12", "1" and **Done** for a typed number.
- Otherwise (`p` = 1, your own part) the tick writes at once.

The bought quantity `g` fills wants in this order: (1) wants where you have an unbought claim, oldest want first; (2) wants nobody claimed, oldest first; (3) only after the confirmation above, wants others claimed, oldest first. Per want, `take = min(remaining g, wanted − bought)`:

1. If your allocation is below your bought part + take, raise it (`setBuyerAllocation`). In step (3), lower the other buyer's allocation by the same amount, only if they are an active member.
2. `setFulfilledQuantity(bought + take)`.

So bought never exceeds what someone claimed, and buying an item that another person claimed moves the claim to the person who bought it, with an activity line "Mika bought 新刊 instead of Ren" / 「RenのかわりにMikaが新刊を買えた」. An automatic side effect never writes an allocation for anyone other than you; step (3) happens only after you confirm.

**Not Bought** (tapping a filled tick): your own purchase un-ticks with Undo; someone else's asks "Ren bought this. Mark it not bought?" / 「Renが買えた記録です。買えていないことにしますか？」. It writes the inverse of the tick (below).

**Correct Bought Count…** (item sheet menu): a small sheet with one stepper per want, "Aoi · Bought 1 of 2" / 「Aoi・2個中1個買えた」, writing `setFulfilledQuantity` for that want only. Anyone may correct it, as the server allows.

**Sold Out**, **Available Again**, **Add Price**, **Everything Here Sold Out**: §3.5. Every way to mark an item sold out (the item sheet's bar, a row's swipe and menu, VoiceOver) asks once: "Is 新刊セット sold out?" / 「新刊セットは完売？」 with **Mark as Sold Out** / 「完売にする」 and Cancel. Everything Here Sold Out asks "Is everything at smycke sold out?" / 「smyckeは全部完売？」. Available Again asks nothing. Both keep the Undo toast.

**Remove for Everyone…** (item sheet menu, any member, confirmation naming the wanters): `deletePurchaseNeed` for each want. Not offered when anything is bought; the menu item is disabled with the subtitle "Already bought, so it stays." / 「買えた物があるため削除できません。」

**Edit Name and Price** (your own want): the requester may delete their want and `need.create` the same need ID with a new name and price; the server keeps its allocations and bought count (`server` L440-450). The batch is: delete, create with the same ID, quantity and requester; and, when the want was the item's only want, move its `so1.` and `pp.` keys to the new hash and clear the old ones. For a want inside an item with other wanters, the menu item reads "Fix My Name and Price" / 「自分の分の名前と価格を直す」 with the footer "Your want moves to its own row unless the new name matches." Only the wanter edits their own name, price and quantity.

**Undo** writes each register back only if it still holds the value the action wrote. For `fulfilledQuantity`, if someone changed it since, Undo applies the inverse change (current − take, never below 0) so a purchase recorded in between survives. If anything was left alone, the toast says "Kept Ren's later change" / 「Renのあとの変更はそのままです」. Undoing a removal is `need.create` on the same need ID with the original requester and no item details, which reactivates the want with its buyers and bought count (`server` L440-450; any active member may send it). An answer to a disagreement has no Undo: one device cannot write two values at once again, so an Undo could only write back one of them and drop the other person's purchase or change. An action with nothing to take back offers no toast.

### 3.5 Marks stored on the circle

Stored in the circle's `communicationState` (`circle.communication.set`), which needs no server change. Keys match `^[a-z][A-Za-z0-9_.-]{0,63}$`; values may be strings, numbers, booleans or null (`server` L37).

| Meaning | Key | Value |
|---|---|---|
| This item is sold out | `so1.<itemHash12>` | `true`; `null` clears |
| Price paid for this item, in yen | `pp.<itemHash12>` | integer 1…999,999; `null` clears |
| Everything at this circle is sold out | `memberOutcome` (existing) | `"unavailable"`; `null` clears. Other values written by older builds are shown as nothing. |

- One key per item. The reporter and time shown ("Sold out · Hina, 11:02") come from the operation ledger.
- Two friends marking the same item sold out at the same moment write the same value; the automatic close in §3.6 settles it with no question.
- Deleting an item's last want clears its `so1.` and `pp.` keys in the same batch, so a re-added item never starts sold out.
- Budget: the server counts every entry toward 64 fields and 16 KiB, including null ones, and a written key is never freed (`server` L1079-1086). Before writing a key the circle does not have yet, the client checks for fewer than 60 fields; at 60, Sold Out and Add Price on items without a key are disabled with "This circle can't hold more marks." / 「このサークルにはこれ以上記録できません。」
- Skipping a circle or coming back later is personal, not plan data: "Later" in the next-circle accessory (§5.5) is stored on the device only.

### 3.6 Decisions and automatic resolutions

AGENTS requires concurrent changes to stay visible and forbids silently choosing a winner where that could cause a duplicate or missed purchase. The app splits them in two.

**Settled automatically**, by exactly one device: the one that authored the candidate change with the greatest change hash, as soon as it sees the conflict. It writes an explicit operation, the same one a person would, and the activity says what happened.

| Case | Resolution | Activity (with Undo for the people involved) |
|---|---|---|
| Two equal values written at once to the same field (except `fulfilledQuantity`) | An equal write that depends on both candidates closes it; no value wins. | none |
| The same circle or want added twice at once, with no overlapping value (memo, sold-out keys, quantities) | `resolve_parent` naming the older root and every nested choice; the server merges both lists (`mergeDisjointCircleDescendants`). | "Combined two copies of QP:flapper" |
| Removed while someone recorded a purchase or added a want | Kept. | "Kept 新刊セット: Ren bought it after Aoi removed it" |
| Removed while someone only claimed it, changed a quantity, a mark or a price | The removal stands. | "Aoi removed 新刊セット; Ren doesn't need to buy it" |

While a circle is being combined, the board shows the union of both copies' wants (§9.1) and the rows at that circle keep their status with every control off: no verb, Me Too and the tick dimmed. If the designated device has not settled a conflict 10 minutes after this device first saw it in sync, any member sees it as a one-tap decision ("Combine Lists" / 「リストをまとめる」). The first-seen time is kept on the device for each account, so a relaunch does not restart the 10 minutes, and signing out forgets it; a copy that is not in sync, such as the one read at launch, never adds such a decision.

**Decided by a person** (the Decide sheet, §5.7): everything else. These are rare and real.

| Case | Question | Choices |
|---|---|---|
| Over-claimed want (§3.2) | "Who's buying Aoi's 新作カードゲーム?" / 「Aoiの新作カードゲームは誰が買う？」 | One per buyer: "Ren" (subtitle "Sora's claim is removed"), "Sora"; for Aoi only, also "Both — I want 2" (writes her quantity). Choosing lowers the other buyers' allocations as an explicit act. |
| `fulfilledQuantity` written twice at once | "How many of Aoi's 新刊セット were bought?" / 「Aoiの新刊セットは何個買えた？」 | "Count Both: 2 — Ren +1, Sora +1" = base + Σ(candidate − base), where base is the value of the last assignment every candidate descends from (ledger); then each distinct candidate ("1 — only one was bought"). Equal candidates from different people are not collapsed into one silent answer. A write that depends on both candidates closes the conflict (`registerCandidates` uses the causal frontier, `document` L2286-2304), including a write of the value both recorded: Automerge's `getAll` returns a set, so the setter asks the ledger's conflict inventory before treating an equal value as a no-op, as the server's `hasRegisterConflict` does. |
| `wantedQuantity` written twice at once | "How many does Aoi want?" / 「Aoiはいくつ欲しい？」 | "2 — set by Aoi", "3 — set on Aoi's iPad"… |
| An allocation written twice at once with different values | "Is Ren buying Aoi's 新刊?" / 「RenはAoiの新刊を買う？」 | "Yes, 1 — set by Ren", "No — set by Mika" |
| A sold-out key or `memberOutcome` set and cleared at once | "Is 新刊セット sold out?" / 「新刊セットは完売？」 | "Sold out — Hina", "Still available — Sora" |
| A price paid written twice with different values | "What did 新刊セット cost?" / 「新刊セットはいくらだった？」 | "¥1,000 — Ren", "¥1,200 — Hina" |
| A circle or want added twice with overlapping values | One question per overlapping value, answered in one sheet, sent as one `resolve_parent` | Each value with who set it. Item counts are never offered as alternatives: combining keeps both lists. |

All of a want's open questions appear together in one sheet. Calls: `resolveDocumentConflict(conflictID:selectedChangeHash:)` (store L1947); `circleParentResolutionInventory` / `needParentResolutionInventory`, then `resolveCircleParent` / `resolveNeedParent` (store L1900, L1921).

### 3.7 Walking order

Circles are never ordered by `wcID`. The plan list is sorted by:

1. Day (catalog day of the circle).
2. Hall group in walking order: East 1–3, East 4–6, East 7, West 1–2 (and West 3–4, South 1–2, South 3–4 when the catalog has them), using the catalog area order.
3. Block in catalog block order (`ComiketBlockWC.id`), wall blocks with their hall.
4. Space number, then a before b.

Items inside a circle follow §3.1. Nothing reorders because of a state change (§7.4).

### 3.8 Member identity

- Every person is shown as a face plus a name. The face is the avatar, or a monogram on the member colour: the first grapheme of the display name, white, `.semibold` rounded; when two active members share a first grapheme, both use their first two graphemes ("Ao", "An").
- **Member colour** is assigned on the client by join order: members sorted by `joinedAt`, removed members included so nobody's colour shifts when someone leaves. Index `i` takes palette entry `i mod 8`:

| # | Name | Hex | White text contrast | Sample member |
|---|---|---|---|---|
| 0 | Indigo | `#4C5FD5` | 5.38:1 | Mika |
| 1 | Teal | `#0E7C73` | 5.06:1 | Aoi |
| 2 | Rust | `#B8562B` | 4.77:1 | Ren |
| 3 | Plum | `#8E4FB0` | 5.39:1 | Hina |
| 4 | Green | `#2E7D32` | 5.12:1 | Sora |
| 5 | Rose | `#C03B6B` | 5.15:1 | Yuki |
| 6 | Slate | `#56677A` | 5.81:1 | — |
| 7 | Amber | `#9A6700` | 4.87:1 | — |

- The eight hues are spread around the wheel (no two blues), so two members are never told apart by a near-identical tint.
- Dark mode keeps the same fills for monograms (white text still passes) and lightens rings and chip tints by mixing 25% white so they stay at 3:1 against `#1C1C1E`. A unit test asserts every pair.
- The colour is identity only. It never encodes state, and a name or "You" always appears next to it.
- A removed member keeps their face and colour in rows, with "(left)" / 「（退出）」 after the name.
- Avatars use `AvatarView` from the abandoned IA v2 branch (`redesign/10-cleanup:ComiNavi/DesignSystem/AvatarView.swift`) with its hash colour replaced by the join-order colour. Sizes: 20 (chips), 28 (activity, face pile), 32 (sheets), 72 (person page).

---

## 4. Information architecture

### 4.1 Tab map

```
Shared Plans tab (NavigationStack; tab badge = unread events that touch you)
├─ Plan screen  [root; title menu: plans and plan actions]          §5.2, §5.11
│   ├─ push  Circle screen                                          §5.4
│   │    ├─ push   Circle page (catalog detail, no plan links back)  §5.10
│   │    ├─ sheet  Item sheet ─ sheet Correct Bought Count           §5.6
│   │    └─ sheet  Add an Item                                       §5.9
│   ├─ push  Circle page (circle row's context menu)                 §5.10
│   ├─ sheet  Item sheet                                             §5.6
│   ├─ sheet  Decide                                                 §5.7
│   ├─ sheet  Add to Plan (favorites, search) ─ push Add an Item     §5.8
│   ├─ push  People and Settings                                     §5.12
│   │    ├─ push  Person page                                        §5.13
│   │    ├─ push  Who Owes Whom                                      §5.18
│   │    └─ push  Activity                                           §5.17
│   ├─ push  Your wants (your own Person page)                       §5.13
│   ├─ push  Activity                                                §5.17
│   └─ push  Unsent changes (recovery)                               §5.19
├─ sheet  New Plan                                                   §5.16
├─ sheet  Join with an Invite Link (paste)                                   §5.15
└─ push   Archived Plans                                             §5.11
App-wide: sheet  Join Plan (from a universal link)                   §5.15
App-wide on event days: next-circle accessory                        §5.5
Explore / Circle detail: "Add to Plan" + "In Summer run" section    §5.10
Map: plan circles with state, selection card links to Circle screen  §5.20
Profile: Inbox (all plans) and Notification Settings                 profile-v2.md
```

Pushes are places you browse; sheets are tasks that end (add, decide, correct, join, create). The Circle screen is a push so Back returns to the same scroll position in the plan. The circle page is a place too, so it is pushed, as it is from Explore and the Map.

### 4.2 Entry points from outside the tab

| From | What | Lands on |
|---|---|---|
| Universal link `https://cominavi.net/join/<token>` or `cominavi://join/<token>` | Join Plan sheet over any tab, queued until any sheet or cover on screen has finished dismissing (dx §12.2 #12) | After "Join": Shared Plans tab, the joined plan selected, toast "You joined Summer run" / 「夏コミ買い出しに参加しました」. |
| Push notification or Profile inbox row | The event's circle | Shared Plans tab → plan selected → Circle screen; an item event also opens the Item sheet; a decision opens the Decide sheet. The plan is the event's own, whichever plan the tab showed. When the plan is not among your plans, the tab asks the service for the list once; if the plan is still absent, the toast "You can no longer open this plan" / 「このプランは開けなくなりました」 shows and nothing opens ("Couldn't load your plans" / 「プランを読み込めませんでした」 when the list can't be fetched). |
| Next-circle accessory (event days) | The next circle | Shared Plans tab → Circle screen. |
| Circle detail (Explore, Map, X matches) "Add to Plan" | The Add an Item sheet for that circle | Stays on circle detail; its "In Summer run" section shows the new item (§5.10). |
| Map selection card "2 items wanted here" | — | Shared Plans tab → Circle screen. |
| Signed-out "Sign In" on this tab | — | Presents the sign-in sheet directly. |

### 4.3 Which plan the tab shows

- The tab shows one plan at a time: the last plan you opened for the open catalog's Comiket (stored per user and Comiket, as today in `SharedPlanManagementPresentation.swift:18-75`). The stored plan may be for another Comiket, such as one you just joined, and stays open. With no stored choice, it opens the active plan for the open catalog's Comiket changed most recently; the tab never asks which plan to open first.
- If you have plans only for other Comikets, the tab shows the most recent one with the notice in §5.2.4.
- The plan list for the title menu comes from `activePlans(comiketNo:)` (store L2018) for every Comiket you have plans in.

---

## 5. Screens

Measurements are for iPhone 17 Pro (402 × 874 pt) at the default text size; every screen is also checked at 375 pt (iPhone SE, §6). Spacing tokens are ComiNavi's (`Spacing.small` 8, `.medium` 12, `.large` 16, `.screenGutter` 20). Radii stay at 16 or less on anything drawn by hand (owner rule). Glyph names are SF Symbols (Decision 47).

**Buttons**: Me Too, the verb and the intro's secondary button are flat capsules on `tertiarySystemFill` with a 44 pt hit area (§5.3), whose fill already shows the button shape and follows Increase Contrast; other secondary buttons use `.buttonStyle(.bordered)` with `.buttonBorderShape(.capsule)` and `.tint(.primary)`. Every lime fill (the one primary action of a screen, the selected lens) carries a near-black label (`#141414`, 9.8:1 on `#A3D21B`); white is never drawn on lime. On iOS 26 a bottom primary action is a `.glassProminent` capsule tinted lime with the label forced to near-black, inside `safeAreaBar(edge: .bottom)` with no slab; on iOS 18 it is the same capsule on a `.bar` slab with a top hairline. Sheet toolbars on iOS 26 use `Button(role: .close)`, which the system draws as a neutral glass `xmark`, and `Button(role: .confirm)`, whose `checkmark` takes the app tint: olive `#4F6B00` in both appearances (white glyph 6.1:1), never lime; on iOS 18 they are text buttons ("Cancel", "Done"). A contrast unit test asserts every label and fill pair.

### 5.1 Tab root states

| State | What shows |
|---|---|
| Signed out (demo only) | Inline title "Shared Plans". The intro block below with **Sign In** (primary) and **I Have an Invite Link** (secondary, opens the paste sheet; joining then asks for sign-in first). |
| Signed in, no plans | Same intro block with **New Plan** (primary) and **Join with an Invite Link** (secondary). |
| Loading the plan list (first launch only) | The Plan screen's real rows, redacted (§5.2.7). Never a lone spinner. |
| One or more plans | The Plan screen of the selected plan. |

**Intro block** (custom, scrolls; left-aligned, `Spacing.xxxLarge` 32 from the top safe area):

- Title, `.largeTitle` rounded bold: "Shop Comiket Together" / 「みんなでコミケの買い物」.
- Body, `.body` secondary, at most 2 lines at the default size: "Share one list with friends: who wants what, and who's buying it at each circle." / 「友達とリストを共有。誰が何を欲しいか、どのサークルで誰が買うかが一目でわかります。」
- A real item row (§5.3) rendered with sample data (wanted by Aoi, Ren and You · "Ren is buying all 3"), on a card surface, `accessibilityHidden(true)`.
- Buttons: full-width capsules 50 pt high, 12 pt apart, primary then secondary.

### 5.2 Plan screen

The plan's home.

#### 5.2.1 Container

The list is a `UICollectionView` with `UICollectionLayoutListConfiguration(appearance: .insetGrouped)`, a diffable data source and `UIHostingConfiguration` cells, inside a `UIViewControllerRepresentable`. The Circle screen uses the same container. SwiftUI `List` keeps its `contentOffset` when rows insert above and does not let the app choose the insertion animation; the collection view lets the update keep the first visible row exactly where it was (§7.3) and gives system swipe actions, context menus and cell highlight. Settings-style screens and sheets stay SwiftUI `List`.

The background is `systemGroupedBackground`.

#### 5.2.2 Navigation bar

- **Title**: the plan name, inline, with `.toolbarTitleMenu` so the system draws "Summer run ⌄". Menu contents in §5.11. A long name truncates in the middle of the title space; the leading face pile takes about 90 pt, leaving about 190 pt for the title and its chevron at 402 pt.
- **Subtitle** (iOS 26 `.navigationSubtitle`): "C104 · 6 people" / 「C104・6人」, replaced by the sync text when it is not up to date (§8.2), and by the reason when editing is not possible (§8.1), ahead of "Offline". The subtitle is always present, so its line never appears or disappears.
- **iOS 18 sync glyph**: a fixed 44 × 44 trailing toolbar item, before Add, that is empty when synced and shows `icloud.slash` (or `exclamationmark.icloud`) with opacity 0/1 otherwise; tapping it shows the sync text in a popover. The bar's height never changes.
- **Leading item**: the **people button**, Apple's collaboration pattern (Notes, Freeform): up to three 28 pt faces overlapping by 8 pt, then "+3" in `.caption.semibold`. It opens People and Settings (§5.12); the title menu has the same destination as a labelled item. Until §5.12 is built, both open the existing plan information screen. On iOS 26 the item uses `.sharedBackgroundVisibility(.hidden)` so the faces are not wrapped in a glass halo; the faces carry no rings. `.accessibilityShowsLargeContentViewer()`, label "People: Mika, Aoi, Ren and 3 more" / 「メンバー：Mika、Aoi、Ren 他3人」, hint "Opens people and settings".
- **Trailing item**: **Add** (`plus`): opens Add to Plan (§5.8). VoiceOver "Add Circles" / 「サークルを追加」. Always in place, so the bar never changes between states; disabled (drawn dimmed by the toolbar) when editing is not possible, with the reason in the subtitle beside it (§8.1).

There is no bell and no info glyph. Notifications live in Profile; plan activity is a row in the list (§5.2.4).

#### 5.2.3 Lens bar

Attached for the life of the screen under the navigation bar: `safeAreaBar(edge: .top)` on iOS 26, so the bar's scroll-edge effect covers it; on iOS 18 a `safeAreaInset(edge: .top)` on `.bar` material, with `.toolbarBackground(.visible, for: .navigationBar)` in the same material and one hairline under the inset, so there is no seam. Its contents change; the bar itself is never attached conditionally (dx §12.2 #15). At compact height (iPhone landscape) and at accessibility text sizes, the chips are the first row of the list instead and scroll away; the bar is still attached, empty, and the list's top inset drops to 0.

Three **lens chips**, single selection, 16 pt leading inset under the bar (none in the list row, which already has the cell's inset), 8 pt apart. They fit without scrolling at 375 pt in English and Japanese at the default size (checked in the screenshot matrix); at larger sizes the row scrolls with a 48 pt trailing edge fade, wide enough to fade a cut chip's text and not only its capsule edge.

| Lens | English | Japanese | Count | Shows |
|---|---|---|---|---|
| All | All | すべて | items in the plan | Every circle and item. |
| To Buy | To Buy | 買う物 | your unbought items that are not sold out | Circles where you are buying something; your items as errand rows (§5.3.2); a last row per circle "Also wanted here: 2 more" / 「ここで他に2点」 → Circle screen. |
| Needs a Buyer | Needs a Buyer | 買う人未定 | items with a want that needs a buyer | Items with any want that needs a buyer and is not sold out. |

Chip: on iOS 26, glass capsules in a `GlassEffectContainer` with `.glassEffect(.regular.interactive())`; the selected chip is tinted lime with a near-black label. On iOS 18, a `.thinMaterial` capsule fill, selected lime. at least 34 pt visible (7 pt vertical padding, so the capsule grows with the text), 44 pt hit area; label `.subheadline.semibold`, count `.subheadline` `.secondary` with `.monospacedDigit()` and a minimum width of two digits, so a count gaining a digit never shifts the chips beside it. Chip text is capped at `.accessibility1` with the large content viewer. One highlight slides between chips (dx §12.2 #17): a single capsule drawn behind the row at the selected chip's bounds, read through an anchor preference and animated with a spring on the lens. The chip's own glass stays attached and turns to `.identity` when selected, so the view structure never changes and the label never fades mid-switch. `.sensoryFeedback(.selection)`. The container is `.accessibilityElement(children: .contain)` labelled "Show" / 「表示」; each chip reads "To Buy, 2 items" with `.isSelected`.

The selected lens persists per plan, in this device's defaults under a key namespaced by the server environment; a Debug scenario launch clears it. A plan you have never filtered opens on All, on every day; the day-of "what next" is the accessory (§5.5).

#### 5.2.4 List structure

Top to bottom:

1. **Notice section** (no header). Which rows it holds is decided when the screen appears and when you return to it, never while you look at it; the catalog's days, which say whether the event is over, arrive just after the screen appears and are part of that first decision; a row's text updates in place. A row whose cause clears while you look stays and says so: "Nothing left to decide" / 「決めることはもうありません」 and "You can edit now" / 「編集できるようになりました」, which open nothing, and "Who owes whom · Nothing for you to settle" / 「精算・自分の精算はありません」, which still opens Who Owes Whom. Invite is the exception: it follows the member list as it is, because a new plan's member list arrives after the plan opens, and the row goes once someone joins.
   - Unsent changes: `exclamationmark.icloud` + "Some changes didn't reach your friends" / 「一部の変更がメンバーに届いていません」 → Unsent changes (§5.19).
   - Decide: `exclamationmark.triangle.fill` (orange) + "1 thing to decide" / 「決めることが1件」 → the Decide sheet for the oldest open decision (§5.7).
   - Can't edit yet: §8.1's reason, when edits are disabled.
   - Other Comiket: "This plan is for C105. Open the C105 catalog to see circle names and spaces." / 「このプランはC105用です。C105のカタログを開くとサークル名とスペースが表示されます。」 with a **Switch to C105** button.
   - Invite (while you are the only member): `person.badge.plus` + "Invite friends to this plan" → Invite People with the Share Invite Link row (§5.14).
   - Who owes whom (after the plan's last event day): `yensign.circle` + "Who owes whom · You owe ¥4,700" / 「精算・4,700円の支払い」 → §5.18.
   A decision that arrives while you are looking shows on its item's status line and is announced; the notice row appears the next time the screen appears.
2. **You section** (no header), decided on appear like the notices:
   - **Your wants**: `heart` + "Your wants · 1 of 3 bought" / 「自分の欲しい物・3点中1点買えた」, one catalog string per language, chevron → Your wants (§5.13). Shown when you want anything in this plan.
   - **Latest activity**: the actor's 28 pt face; the sentence `.subheadline`, up to two lines, "Ren bought 新刊セット ×3" / 「Renが新刊セット×3を買えた」, the item and its count joined by a no-break space in English and Korean and by nothing in Japanese and Chinese, so "×3" never starts a line, and an item name of up to 12 characters kept whole with word joiners, so 「新刊」 never breaks between 新 and 刊; under it the circle `.footnote` secondary, one line, "QP:flapper"; time `.footnote` secondary trailing ("10:42"), chevron → Activity (§5.17). The circle has a line of its own so a long circle name never breaks into the sentence. At accessibility sizes the sentence wraps without a limit and the time moves under it. Shown when there is activity in the last 24 hours.
3. **Day header section** per day (§5.2.5), then **hall header sections** and **circle sections**: each circle is one section whose first row is the circle row (§5.2.6) and whose next rows are item rows (§5.3). A circle with no items has one row "Nothing wanted yet · Add an Item" / 「まだ欲しい物がありません・アイテムを追加」 → Add an Item (§5.9).
4. **Earlier** / 「過去の日」 (event days only): one section with an outline row per earlier day, "Day 1 · Sun, Aug 11 — 7 of 9 bought, 1 sold out" / 「1日目（日）8/11 — 9点中7点買えた・1点完売」, collapsed; expanding shows that day's circles inline (`UICellAccessory.outlineDisclosure`).

On the event days the current day's sections come first and earlier days fold into Earlier. Before the event, days run in order. There is no day picker.

#### 5.2.5 Day and hall headers

Each is its own header-only section, so adding a circle never re-composes another circle's header.

- **Day header**: `UIListContentConfiguration.prominentInsetGroupedHeader()`, `.title3.bold` "Day 1 · Sun, Aug 11" / 「1日目・8月11日（日）」, the weekday in full-width brackets after the date in Japanese, Korean and Chinese; on the day itself "Today · Day 1" / 「今日・1日目」. Second line `.subheadline` secondary, counting what the lens shows: "8 circles · 3 of 10 bought" / 「8サークル・10点中3点買えた」. `.isHeader`.
- **Hall header**: `.footnote.semibold` secondary, "East 1–3" / 「東1–3ホール」. English is not uppercased.

#### 5.2.6 Circle row

The first row of each circle section: a real cell with highlight and the system disclosure accessory, pushing the Circle screen.

```
[cut 30×42]  QP:flapper                                  [Sold out]  3  ›
             East A04a · Wall
```

- Circle cut thumbnail 30 × 42 pt, radius 6, hairline. Hidden at accessibility text sizes, where the row stacks: the name and space, then the pill and "3 items" on a line of their own under them. At other sizes the same stack (with the cut) is used whenever the space line would not fit beside the pill and the count; the space line is never truncated.
- Name `.headline`, one line, tail truncation at default sizes, wraps at accessibility sizes. Full-width ASCII is folded to half-width for display ("ＱＰ：ｆｌａｐｐｅｒ" reads "QP:flapper"); kana and kanji are untouched.
- Second line `.footnote` secondary: the space as one token ("East A04a" / 「東A04a」, `SpaceToken`), then " · Wall" / 「・壁」 for wall circles.
- Trailing: "Sold out" / 「完売」 pill (`.caption.semibold`, capsule, `Color.primary.opacity(0.08)` fill) when the whole circle is sold out; the item count `.subheadline` secondary `.monospacedDigit()`, counting the item rows the lens shows under it, as the day header does; the disclosure chevron.
- A circle whose catalog is not open reads "C105 circle" / 「C105のサークル」 with no space; items work normally.
- Context menu: "Circle Page" / 「サークルページ」 (`doc.text`, pushes the circle page, §5.10) and "Show on Map" (`map`) when the circle is in the open catalog, then "Everything Here Sold Out" / "Available Again", "I Can't Get My Items Here" (when you are buying here). The row itself opens the Circle screen, where the plan's items are; the menu is the shortcut to the catalog's page.
- Height ≥ 56 pt. VoiceOver: "QP:flapper, East A04a, wall, 3 items" + hint "Opens the circle".

#### 5.2.7 Loading and empty

- **Plan not on this device yet** (first open after joining), and while an active plan's first sync is on its way with no member list on the device or no edit permission yet: three circle sections with two item rows each, in the real layout with placeholder data, `.redacted(reason: .placeholder)`, so nothing changes height when the plan arrives. The subtitle reads "Getting the plan…" / 「プランを取得中…」. While the tab root waits for the plan list, the same skeleton sits under the Plan screen's chrome: a placeholder face pile, a disabled Add and the lens bar with redacted chips, which the Plan screen also redacts until its board arrives; the people button shows three grey faces until the member list is known. The notices are decided when the board arrives, not from the skeleton, and the board's first frame already has them. When the open catalog is this plan's Comiket, the board also waits for its first lookup of the plan's circles, which reads the device, so the first frame has its day and hall headings and circle names and no row moves after it; circles added later do not hide the board. Offline, or when the member list cannot be fetched, the board shows without it. The board waits at most 5 seconds, counted from when it starts to wait, and stops at once when an attempt fails; it then shows and stays, through every later attempt and when the session connects at last. A plan joined in the queue on a bad network is readable soon. After the first sync, a copy that Try Again rebuilds waits for its own first sync in the same way.
- **Empty plan**: a `ContentUnavailableView` overlay: "Add the first circle" / 「最初のサークルを追加」, "Search the catalog, or pick from your favorites." / 「カタログを検索するか、お気に入りから選びます。」, actions **Search Circles** / 「サークルを検索」 (prominent) → Add to Plan with the search field focused, and **Add from Favorites (12)** / 「お気に入りから追加（12）」 → Add to Plan showing your favorites (hidden with no favorites for this Comiket). The actions are hidden when editing is not possible (§8.1). The notice section stays above it.
- A circle header shows its item count; a circle with nothing wanted shows none, because its "Nothing wanted yet · Add an Item" row says so.
- **Empty lens**: a `ContentUnavailableView` in the list area:
  - To Buy: "Nothing for you to buy yet" / 「まだ自分が買う物はありません」 — "Tap I'll Buy on anything that needs a buyer." / 「買う人未定のアイテムで「自分が買う」をタップします。」 — **Show Needs a Buyer** / 「買う人未定を表示」.
  - Needs a Buyer: "Everything has a buyer" / 「すべてに買う人がいます」 with `checkmark.circle`.

### 5.3 Item row

One component for every list of items (Plan screen, Circle screen, circle detail, Person page). Peers share the same structure and type ramp (dx Rule 1).

#### 5.3.1 Standard row

```
( )  新刊セット                                           ¥1,500
     (M)(R)(H) You ×2 · Ren · Hina                   [+ Me Too]
     ◌ No buyer yet for 1 of 4                       [ I'll Buy ]
```

| Part | Content | Type | Notes |
|---|---|---|---|
| Tick | Leading, 44 × 44 pt hit area, 24 pt `circle` / `checkmark.circle.fill` (accent) aligned with line 1 | — | §5.3.3. |
| Line 1 | Item name; price trailing | name `.body.semibold`; price `.subheadline` secondary `.monospacedDigit()` | Name wraps to 2 lines at most at default sizes. Price "¥3,000" / 「3,000円」. With no price, the price slot shows nothing, or **Add Price** (`.footnote`, borderless) once the item has anything bought. |
| Line 2 | The wanters in the order they asked: up to three faces, overlapping, then their names as plain text, "You ×2 · Ren · Hina" / 「自分 ×2・Ren・Hina」; **Me Too** trailing when you are not a wanter | `.footnote.medium`; your name primary, the others secondary; 44 pt band with Me Too, 30 pt without | No label and no tinted capsules (owner feedback 2026-12-18: the coloured chips read as noise). The names that do not fit fold into "+2"; yours is never folded. At accessibility sizes the names wrap under the faces. |
| Line 3 | Status (§3.3): glyph then words, secondary; one verb trailing | `.subheadline`; 44 pt band with a verb, 30 pt without | Up to two lines at default sizes, then tail truncation; unlimited at accessibility sizes. The full text is in the VoiceOver label and the item sheet. |

**Bands** (lines 2 and 3): a row button never wraps inside its capsule. At the default size and smaller, the text wraps to two lines beside it. Above the default size, the button moves under the text, leading-aligned, when the text would not fit on one line beside it or the button would take more than 45% of the band; at accessibility sizes it always does.

**Wanter faces** (display only): 20 pt faces with a 1.5 pt ring in the cell colour, each overlapping the one before by 30%, earlier faces on top. A fully bought want puts a small `checkmark.circle.fill` in the accent text colour on the face's bottom-trailing edge, so ticking an item changes no width. Your name reads "You" / 「自分」. " ×2" follows a name only when the quantity is 2 or more.

**Row buttons** (the verb): a flat capsule, 30 pt visible inside a 44 pt hit area, 12 pt horizontal padding, dimmed while pressed. **I'll Buy** is the row's call to action: accent text on an 18% accent tint. Decide is primary text on `tertiarySystemFill`. When off, the verb has secondary text on `tertiarySystemFill`. Me Too has no capsule (below).

**Me Too**: a quiet text button, `plus` + "Me Too" / 「自分も欲しい」 in `.footnote.semibold`, secondary, with no capsule; the only filled button in a row is the next step (I'll Buy or Decide). Hidden when the item is sold out.

**Verb** (one at most, a row button, `.subheadline.semibold`; none while the circle is being combined, §3.6):

| Verb | Shown when (first match) | Glyph |
|---|---|---|
| Decide / 決める | the item has an open decision | `exclamationmark.triangle`; opens the Item sheet until the Decide sheet (§5.7) is built |
| I'll Buy / 自分が買う | a want needs a buyer, and the item is not sold out | `bag` |
| none | otherwise | — |

**Hit areas**: the tick sits alone in the leading column; Me Too and the verb sit in the trailing column, each centred in its own 44 pt band, and the bands do not overlap. The status line uses the full width when no verb shows; its height never changes.

**Taps**: selecting the cell opens the Item sheet (§5.6). A tick, Me Too, verb or Add Price that is off (§8.1) is drawn dimmed but still takes its tap: it shows the reason as a toast with no Undo, announced to VoiceOver, and opens nothing. The tick, Me Too and the verb are SwiftUI `Button`s laid out beside the text, never inside another button's label, so each takes only its own taps. A UI test asserts that tapping each of them never opens the Item sheet and that tapping the name does.

**Height**: about 124 pt at the default size (8 + 22 + 44 + 44 + 6). Rows of one circle share the same structure, so the list never re-flows when one row changes state.

**Surfaces**: bought rows keep the name and chips at full strength; the filled tick and the status say it. Sold-out rows keep full strength with the `xmark.circle` status; no strikethrough (it hurts CJK legibility). Nothing is dimmed.

#### 5.3.2 Errand row (To Buy lens)

```
( )  アクリルスタンド                                    ¥1,500
     for (H) Hina                                     [Decide]
```

About 80 pt. Line 2 is "for" / 「〜の分」 followed by the chips of the wanters you are buying for, with the quantities you claimed (×N from 2). When Put on Your List by someone else, "· added by Mika" follows in `.footnote` secondary. When another person is also buying the same want, the line reads "Hina is also buying this" / 「Hinaも買う予定」 and the verb is Decide. Bought errands keep their place with a filled tick.

#### 5.3.3 The tick

The tick is the one control that records a purchase, on every screen and every day, as Reminders' circle is. Its effect is §3.4 "Bought": immediate for one copy of your own part; otherwise one alert that holds the confirmation and the count together. An answer never opens a second alert. While you are buying part of the item, the tick is filled once every copy you took is bought, whoever still has copies to buy; otherwise it is filled when every wanted copy is bought. Tapping a filled tick is Not Bought. Haptic `.success` and `.symbolEffect(.bounce)` on the check. Off (dimmed, empty or filled, with the row's reason as its VoiceOver hint) while edits are not allowed (§8.1); a tap then shows the reason (§5.3.1). An item with a change of yours that is late shows a `clock` glyph after its status, VoiceOver "not sent yet", until the change is acknowledged. Late means: the plan is offline, or the change has waited 5 seconds for the server. A change that the server takes at once draws no glyph.

#### 5.3.4 Swipe actions and context menu

Each mirrors a visible control; none is the only way to do anything.

- Leading swipe: the tick's action (Mark as Bought / Mark as Not Bought), with the same confirmations.
- Trailing swipe: Mark as Sold Out (asks once, §3.4) / Available Again.
- Context menu, with the item's summary as the preview: Mark as Bought, I'll Buy, Me Too, Put on Someone's List, Mark as Sold Out, Open Item.

#### 5.3.5 VoiceOver, Voice Control, Full Keyboard Access

- VoiceOver: the row is one element. Label: "新刊セット, 3,000 yen. Wanted by Aoi, Ren 2, and you. Bought by Ren." / 「新刊セット、3,000円。欲しい人：Aoi、Ren 2個、自分。Renが買えた。」 Hint: "Opens the item." Custom actions, only those that apply: "Mark as Bought", "I'll Buy", "Me Too", "Change My Quantity" (opens the Item sheet with focus on your stepper), "Mark as Sold Out", "Decide".
- Voice Control: the row's input label is the item name, so "Tap 新刊セット" opens the Item sheet, where every action is its own named button. Full Keyboard Access: Tab reaches the row, Space opens it, Tab-Z lists the custom actions.
- Tested with VoiceOver, Voice Control and Full Keyboard Access in the UI test plan.

### 5.4 Circle screen

Push from a circle row, the To Buy "Also wanted here" row, the accessory, the map, or a notification. Purpose: everything the group wants at this circle, and ticking what you bought here.

- **Navigation**: inline title = circle name (half-width folded); subtitle (iOS 26) "East A04a · Day 1" / 「東A04a・1日目」. Trailing toolbar: a More menu (`ellipsis` on iOS 26, `ellipsis.circle` on iOS 18; VoiceOver "More"): "Show on Map" (when the circle is in the open catalog), divider, "Everything Here Sold Out" / 「全部完売」 or "Available Again" / 「完売を取り消す」, "I Can't Get My Items Here" / 「ここでは買えない」 (when you are buying here; confirmation "Your 2 items here will need a buyer." / 「ここで買う予定の2点は買う人未定に戻ります。」), divider, "Remove from Plan…" / 「プランから外す…」 (destructive; disabled when anything here is bought or editing is off). Its confirmation reads "Remove QP:flapper from Summer run?" / 「QP:flapperを「夏コミ買い出し」から外しますか？」, with "Its items leave the list for everyone." / 「ここの欲しい物も全員のリストから消えます。」 when the circle has items; once removed, the Circle screen closes. "Show on Map" switches to the Map tab at the circle's space, the way a shared location link does.
- **List** (inset grouped, the same container as the Plan screen):
  1. **Header**, the way to the circle page: cut 88 × 125 pt (radius 8, hairline) left; right column: name `.title3.bold` (wraps), pen name `.subheadline` secondary, space token `.headline.monospacedDigit()` "East A04a", "Day 1 · Sun, Aug 11 · Wall" `.footnote` secondary, genre `.footnote` secondary. When the circle is in the open catalog, the header is a card row like Settings' account row: the card surface, highlight on touch and the system disclosure chevron, and a tap pushes the circle page (§5.10). VoiceOver reads the whole cell, chevron included, as one button: its lines and then "Circle Page" / 「サークルページ」 ("smycke, カセイ, West あ01a, …, Circle Page"), with no hint, since the label already names where it goes. A circle whose catalog is not open has no page to open: its header is a clear row without a chevron, as the rest of the header text. When the whole circle is sold out, a row of its own under the header, in the same card and laid out like a notice row (24 pt glyph column that scales with the text, the separator above it starting at its text): "Everything here sold out · Hina, 10:58" with an **Available Again** text button (one line, 44 pt tall touch target); it is not part of the header's tap. On the card the cut sits 12 pt from the card's edge. At accessibility sizes the header drops its cut and its text starts at the card's 16 pt text inset; the sold-out row drops its glyph and stacks Available Again under the line, both at that same inset, with the separator starting there too, so the card has one left edge. The button's title stays on one line and shrinks slightly (to 80 %) rather than breaking inside a word.
  2. **Items** section, header "Wanted Here · 3" / 「ここで欲しい物・3」: item rows (§5.3) with ticks. Last row: "Add an Item" / 「アイテムを追加」 (`plus`, accent text colour: olive `#4F6B00` light, lime dark) → Add an Item (§5.9). When editing is not possible it is drawn secondary and a tap shows the reason as a toast instead of opening the sheet (§8.1). Footer, one line, digits rolling (`.contentTransition(.numericText())` on the digit `Text` only): "You bought 1 here · ¥1,500" / 「ここで1点買えた・1,500円」, or "You haven't bought anything here yet" / 「ここで自分はまだ買っていません」, worded from your side because the sum counts only what you bought.
  3. **Notes** section, header "Notes" / 「メモ」: a `TextField(axis: .vertical)` with 3–10 lines, placeholder "Cash only, line starts at the wall…" / 「現金のみ、列は壁側から…」. One footer line: "Everyone in the plan can edit this." / 「プランのメンバー全員が編集できます。」, whose text becomes "Saving…" / 「保存中…」 in the same line while a save has waited more than 3 s. Saving rules in §9.8. While the field is focused and someone else edits the notes, a line under the field reads "Hina edited the notes" / 「Hinaがメモを編集しました」 and the merged text appears when the field loses focus.
- **Bottom**: nothing. The tab bar stays visible; on iOS 26 the next-circle accessory sits above it (§5.5). The ticks are the screen's actions, so no bar is needed and nothing changes the bottom safe area on push or pop.
- **Removed while open**: if someone removes this circle or an item you are looking at, the screen stays and the content is replaced in place by "Aoi removed this circle" / 「Aoiがこのサークルを削除しました」 with a Back button. Nothing pops or dismisses by itself.

### 5.5 Next-circle accessory (event days)

The answer to "what next, where" at the thumb.

- iOS 26.1 and later: `.tabViewBottomAccessory(isEnabled:)` on the app's `TabView`, so it shows on every tab, including the Map. When the tab bar is minimized (`tabViewBottomAccessoryPlacement == .inline`) it keeps only its first line, without Later. iOS 18 and 26.0: a bottom `safeAreaInset` bar on `.bar` material with a top hairline, on the Plan screen only, same content, and not in iPhone landscape (§5.21).
- Attached on an event day (a catalog day in the venue's time zone) of the plan the tab shows (§4.3), when that plan is active for the open catalog's Comiket and you are not a viewer. Decided when the scene becomes active, at midnight in the venue's time zone, and once the plans and your profile first arrive after launch; kept for the whole day otherwise, so it never appears or disappears while you use the app.
- Content, one tap target: leading `bag`; "Next: キャッスルカーミラ" / 「次：キャッスルカーミラ」 `.subheadline.semibold`; "East C54b · 1 to buy" / 「東C54b・1点買う」 `.footnote` secondary, the copies you buy there that are not bought yet. Trailing **Later** / 「あとで」 (bordered capsule, small): moves this circle to the end of your order for today, stored on this device only, per person, plan and day.
- "Next" = the first circle of today in walking order (§3.7) where you are buying something unbought and not sold out, with the circles you put Later at the end in the order you put them there.
- On the Circle screen of a circle in that order, the accessory shows the circle after it: "After this: …" / 「その次：…」. At the last one it points back to the first still to visit. When the circle on screen is the only one left: "Last stop today: …" / 「今日の最後：…」.
- Nothing left: `checkmark.circle` and "Nothing left to buy today · 6 bought" / 「今日買う物はもうありません・6点買えた」, the copies you bought today; "Nothing to buy today" / 「今日買う物はありません」 when you neither buy nor bought anything today. Tap → the plan on the To Buy lens.
- Tap on a circle → Shared Plans tab → that Circle screen, replacing what was pushed.
- VoiceOver: "Next circle: キャッスルカーミラ, East C54b · 1 to buy. Button." with the Later action; on a Circle screen it reads the visible title instead.

### 5.6 Item sheet

Opened by selecting an item row. Everything about one item, with every action visible. It has no way to the circle page: the Circle screen, whose header is that way (§5.4), is right behind it.

- Sheet with detents `.fraction(0.64)` and `.large`, so the short detent shows the summary and every want above the bottom capsule; NavigationStack. Inline title = item name; subtitle "QP:flapper · East A04a". Toolbar: close (leading; `role: .close` on iOS 26, "Done" on iOS 18); More menu (trailing): "Edit Name and Price" / 「名前と価格を編集」 or "Fix My Name and Price" (§3.4; your own want only), "Available Again" / 「完売を取り消す」 (`arrow.uturn.backward`; when the item is sold out), "Correct Bought Count…" / 「買えた数を直す…」 (when anything is bought), "Remove for Everyone…" / 「全員分を削除…」 (destructive, confirmation "Remove 新刊セット for Aoi, Ren and you?" / 「Aoi、Ren、自分の新刊セットを削除しますか？」; disabled when anything is bought).
- **List** (inset grouped):
  1. **Summary** (clear row): `.subheadline` secondary "¥3,000 × 3 · ¥9,000 in all" / 「3,000円 × 3・合計9,000円」 (the total only from 2; with no price "3 wanted" / 「欲しい数 3」). No counter word: 個 fits neither a set nor a poster (owner feedback 2026-12-18). Under it the status (§3.3) at `.headline`, which keeps two lines' room (wrapping freely at accessibility sizes), so a longer status after I'll Buy never moves the wants. When bought and no price: **Add Price** / 「価格を入力」 (alert with a ¥ number field; writes `pp.`).
  2. **Who Wants It** / 「欲しい人」: one row per want, not a link: 32 pt face, name `.body`, ×N trailing `.body.monospacedDigit()` from 2; subtitle `.footnote` secondary with that want's buyer: "Ren is buying" / 「Renが買う予定」, "Bought by Ren" / 「Renが買えた」, "Needs a buyer" / 「買う人未定」, "Ren, Hina — check with each other" / 「Ren、Hina — 確認してください」. **Your row** is a `Stepper` labelled "You · ×1" (minimum = bought for you, maximum 999); when editing is off it is the same label without the stepper, since a disabled system stepper still draws its + at full strength. Under it, **Remove My Want** / 「自分の分を削除」 while nothing is bought for you (§3.4). When you are not a wanter, the last row is **I Want This Too** / 「自分も欲しい」 (`plus.circle`, accent text), unless the bottom capsule is already I Want This Too.
  3. **Buying** / 「買う人」, rows that apply; with none, no section (a bare header showed in a plan of one, owner feedback 2026-12-18):
     - **Put on Someone's List…** / 「誰かの買う物にする…」: a `Menu` of active members other than you ("Put on Aoi's List" / 「Aoiの買う物にする」), when a want needs a buyer.
     - **Buy It Instead…** / 「代わりに自分が買う…」, when someone else is buying.
     - **Stop Buying** / 「買うのをやめる」, when you are buying something unbought.
- **Bottom** (`safeAreaBar` on iOS 26, `safeAreaInset` on iOS 18), always attached: one full-width capsule 50 pt with the item's next step: **Mark as Bought** (you are buying something unbought), **I'll Buy** (a want needs a buyer), **I Want This Too** (you are not a wanter); beside it, a grey **Sold Out** / 「完売」 capsule (`xmark.circle`, `tertiarySystemFill`, as wide as its label) while the item is not sold out; it asks first (§3.4). With no next step, Sold Out fills the bar alone. When the item is sold out, the summary says so and **Available Again** is in the More menu; the bar is then empty unless a next step applies, because rows would pass under a bar that only repeated the status. When the circle has no room for another mark, Sold Out is off and "This circle can't hold more marks." sits above it. "I'll Buy" appears only here in the sheet. When editing is off, the reason sits in `.footnote` secondary above the capsule (alone when there is no capsule), and every control is off. The Undo toast sits above whatever the bar holds. On iOS 26 the bottom scroll edge is `.hard`, so rows that pass under the capsule never read through its glass. The list starts 4 pt under the title, with compact section spacing.
- **Removed while open**: the content is replaced in place by "Aoi removed this item" / 「Aoiがこのアイテムを削除しました」 with the close button; the sheet never dismisses by itself.

### 5.7 Decide sheet

A disagreement is a question with names and values (§3.6).

- Sheet, `.presentationDetents([.medium, .large])`. Nav title "Decide" / 「決める」.
- Content (custom, left-aligned): context `.footnote` secondary "新作カードゲーム · 全部アイツのせい" with the cut thumbnail; the question `.title3.bold`; one sentence `.subheadline` secondary that says what happened ("Ren and Sora each said they'd buy it at 11:05. Aoi wants 1." / 「11:05にRen、Soraがそれぞれ買うことにしました。Aoiは1個欲しい。」). When it happened reads "at 11:05" today and "on Aug 10 at 22:58" another day (「8月10日 22:58に」). Both person questions about copies end with how many the wanter wants, so Count Both can be read against it. Japanese sentences run together with no space after 「。」.
- Choices: plain button rows (44 pt+) on card surfaces, no chevrons: the value or person in `.body.semibold`, who set it or what it does in `.footnote` secondary, the person's face leading. One tap decides.
- **Decide Later** / 「あとで決める」: a text button under the choices; swiping down does the same.
- Each answer's Undo toast names the item, because answers come several in a row: "Ren buys 新刊セット" / 「新刊セットはRenが買います」, "Changed how many 新刊セット you want". The toast shows over the sheet, above the next question, and the answers have room under them to scroll clear of it; the room stays after the toast goes, so nothing moves under a finger. When the sheet closes (the last answer, Decide Later, Done or a swipe down), the toast moves to the screen underneath for the rest of its 5 s, so the last answer's Undo shows there; an answer whose write finishes after the sheet closed shows its toast there too. An answer that picks one of two values written at once, or Count Both, records the choice for everyone and has no Undo toast (§3.4).
- The two answers to "How many were bought?" count copies with the same word: 「両方数える：2個」 and 「1個買えた」.
- An answer that records nothing keeps its question on screen with the toast "Couldn't change the plan" / 「プランを変更できませんでした」; the sheet moves on only once the answer is written.
- Footer: "Everyone in the plan will see your choice." / 「選んだ内容はメンバー全員に通知されます。」 and, when more are open, "1 more to decide · Next" / 「あと1件・次へ」. VoiceOver reads it as one button, "1 more to decide, Next", without the dot.
- Someone else decides while the sheet is open: the content becomes "Sora decided: Ren buys it" / 「Soraが決めました：Renが買う」 with Done.

### 5.8 Add to Plan sheet

From the Plan screen's `plus` and the empty state.

- Sheet, `.large`, NavigationStack. Title "Add to Summer run" / 「夏コミ買い出しに追加」. Toolbar: close (`Button(role: .close)`, leading) on iOS 26, **Cancel** before it. `.interactiveDismissDisabled(!selection.isEmpty)`; closing with circles selected asks "Discard 2 selected circles?" / 「選択した2サークルを破棄しますか？」 ("Discard the selected circle?" / 「選択したサークルを破棄しますか？」 for one) with **Discard** / 「破棄」 and **Keep Choosing** / 「選択を続ける」.
- One `List(selection:)` in active edit mode, so favorites and search results share the system selection circles. A selection survives a change of search text.
- `.searchable(placement: .navigationBarDrawer(displayMode: .always))`, prompt "Circle, pen name, or space" / 「サークル名・ペンネーム・スペース」. Focus on open depends on where the sheet came from: "Search Circles" focuses it; `plus` focuses it only when you have no favorites to add, because the keyboard would cover them; "Add from Favorites" does not. Searching keeps the navigation bar (`.searchPresentationToolbarBehavior(.avoidHidingContent)`), so the title names the plan while search is focused.
- Search covers every day of the Comiket and matches the name, kana and pen name, in any kana and width, by every word typed. A space-like query ("a04", "東A04", "A04a") puts the circles at that space first; a block letter matches its case first and any case when nothing does. Then names that start with the query, then the rest, in catalog order; at most 50 results. A circle on both sides of a table ("A05a+b") is one result, found by either side. The search index is built once per catalog, in memory, the first time you type.
- **Before typing**: section "Your Favorites · 7" / 「お気に入り・7」: your map favorites for this Comiket that are not in the plan, in walking order. Row: cut 30 × 42, name `.headline`, `.footnote` "Day 1 · East C54b" / 「1日目・東C54b」. With none left to add there is no header; when nothing else is in the list the sheet shows a `ContentUnavailableView` with the search glyph, "Search Circles" / 「サークルを検索」 and "Search for circles by name, pen name or space." / 「サークル名・ペンネーム・スペースで検索できます。」, and with the Circle.ms import row under the empty favorites that sentence is the section footer. When Circle.ms is linked, a last row "Import Circle.ms Favorites…" / 「Circle.msのお気に入りを読み込む…」 replaces this sheet with the existing import screen, which adds what it finds to the plan.
- **Results** section: the same rows; circles already in the plan show "In Plan" / 「追加済み」, a grey filled checkmark where the selection circle would be, and are not selectable. No match: footer "No circles match “kinoko”." / 「「kinoko」に一致するサークルはありません。」
- **Bottom** (always attached): **Add 2 Circles** / 「2サークルを追加」, **Add 1 Circle** / 「1サークルを追加」; at 0 it reads "Add Circles" / 「サークルを追加」, disabled, drawn as every primary capsule that is off: a grey fill with a grey label (§12). It adds them in one batch (one `circle.presence` operation each, one flush).
- After adding exactly one circle, the sheet pushes Add an Item for it (§5.9, "What do you want at QP:flapper?" / 「QP:flapperで欲しい物は？」) with **Not Now** / 「今はしない」 to finish. After adding several, the sheet dismisses with the toast "Added 3 circles" / 「3サークルを追加しました」; each shows its "Nothing wanted yet · Add an Item" row.

### 5.9 Add an Item sheet

From the Circle screen, a "Nothing wanted yet" row, circle detail, and after adding one circle.

- Sheet, `.large`, NavigationStack. Title "Add an Item" / 「アイテムを追加」, subtitle the circle name. Toolbar: Cancel; **Add** / 「追加」 (disabled until a name is entered). When editing stops while the sheet is open, Add is off and the name section's footer gives the reason (§8.1) with `pencil.slash`. If the circle is not in the plan yet, Add adds the circle and the item together; this sheet has no way to add a circle without an item (owner feedback 2026-12-18: 「サークルだけ追加」 was unclear). Add Circles (§5.8) can still add a circle on its own.
- After adding one circle in Add to Plan it is pushed in that sheet's stack instead: no back button, **Not Now** / 「今はしない」 in place of Cancel, and the question "What do you want at QP:flapper?" / 「QP:flapperで欲しい物は？」 as a `.title2.bold` heading above the name field, where a long circle name can wrap; the bar has no title. Not Now and Add close the whole sheet.
- List:
  1. **Name**: `TextField` focused on open, placeholder "Item name" / 「アイテム名」, `.submitLabel(.done)`; Return adds the item. Under it, preset chips in a wrapping row: 新刊セット, 新刊, 既刊, アクスタ, アクキー, ステッカー, CD, グッズセット. A chip inserts the Japanese term followed by a space and keeps the field focused, so a title can follow. In a non-Japanese UI the chip shows the meaning with the term ("Acrylic stand · アクスタ", "New release · 新刊"); it always inserts the Japanese term, so items added by people in different languages group together.
  2. **How Many** / 「個数」: `Stepper` 1…999, default 1.
  3. **Price** / 「価格」: `TextField` with a leading "¥", `.numberPad`, placeholder "Optional" / 「任意」. Footer: "The price per item, if you know it. Used for who owes whom." / 「わかれば1個あたりの価格を。精算に使います。」
  4. **Similar items here** / 「ここにある似たアイテム」 (last section, always attached; empty when nothing matches): every item at this circle whose name loosely matches what you typed, each with who wants it and a **Me Too Instead** / 「自分も欲しいにする」 button that performs Me Too and dismisses. Loose matching: the item key (§3.1), then remove punctuation and symbols (Unicode P* and S*), fold hiragana to katakana; a match is equality, a prefix, or containment when the shorter name has at least 2 characters. Because it is the last section, it never pushes a field under your finger.
- **Add**: if the circle is not in the plan, `addCircle` (store L1460) then `createPurchaseNeed` (one batch). Dismisses; the new row inserts as in §7.3. Works offline.

### 5.10 Circle detail integration

`CircleDetailView` (Explore, Map, X matches) keeps one action row: **Favorite** and the plan control. "Show on map" stays in the location card above it.

- Styles (owner feedback 2026-12-18): **Add to Plan** is the page's primary action, lime fill with dark text. **In Plan** is accent text on an 18% accent tint, so it reads apart from Add to Plan and from Favorite. **Favorite** is always secondary; "Favorited" with the filled star says it is on. Signed out, "Plan with Friends" is secondary. The view stays UIKit (`CircleDetailActionsView`, #102) and keeps its accessibility identifiers.
- Copying the space code plays the `.success` haptic. The light impact before it was too weak to notice.

- **Add to Plan** (`cart.badge.plus`) opens Add an Item (§5.9) for this circle in the tab's current plan (§4.3). Its subtitle is the plan's name instead of the circle's, since the page already names the circle; with several active plans for this Comiket, its title is a menu that picks the plan. With no active plan for this Comiket, Add to Plan opens New Plan, whose footer reads "Next, add what you want at this circle." / 「次に、このサークルで欲しい物を追加します。」, and Add an Item follows in the new plan.
- When the circle is in the tab's current plan, the control is **In Plan** / 「プランに追加済み」 (`checkmark.circle`), a `Menu`: "Add an Item", "Open in Summer run" / 「夏コミ買い出しで開く」, divider, "Remove from Plan…" / 「プランから外す…」 (destructive; disabled when anything here is bought or editing is off; the confirmation of §5.4 points at the control, and a toast "Removed from Summer run" / 「夏コミ買い出しから外しました」 follows). Add to Plan and In Plan are two controls that take the same slot, never one menu whose label changes width (dx §12.2 #16).
- **"In Summer run" section**, one for each active plan of this Comiket that has the circle, including plans other than the tab's current one: header "In Summer run" / 「夏コミ買い出し」 (`.title3.semibold`); a card of the circle's item rows (§5.3) with their verbs, context menus and the item sheet on tap; "Add an Item" as the card's last row (accent). "Open in Summer run ›" under the card switches to the Shared Plans tab and pushes the Circle screen. This section never pushes the plan inside the circle detail's own stack. Each plan in a section syncs while the page is open, and the plan Add an Item adds to syncs while that sheet is open (§9.5).
- From the Circle screen's header and the circle row's "Circle Page", circle detail is pushed on the Shared Plans stack, and Back returns to where you were. It hides the plan control and the "In Summer run" sections, so there is no route back into the plan from inside the plan. The record is read from the device before the push, so the page arrives complete.
- Signed out: the plan control reads **Plan with Friends** / 「友達とプラン」 (`person.2`) and presents sign-in. When the label does not fit beside Favorite, the row stacks the two buttons.

### 5.11 Title menu

The `toolbarTitleMenu` holds the plan switcher and the plan's actions, labelled:

```
Plans                                         (inline Picker)
  ✓ Summer run             C104 · 6 people
    Day 2 crew             C104 · 3 people
    C105 Plans  ▸          (submenu, only when plans for other Comikets exist)
─────────────
  Rename…                  (owner; pencil, alert)
  People and Settings
  Who Owes Whom
─────────────
  New Plan…
  Join with an Invite Link…
  Archived Plans
```

- The plans are an inline `Picker`, so the checkmark and the VoiceOver selection come from the system. A plan with unread events shows a dot in its subtitle row.
- **Rename…** / 「名称変更…」 with `pencil` opens the alert "Rename Plan" / 「プラン名を変更」 with the name in a text field, **Cancel** and **Save** (`renamePlan`, store L953). Editors do not see it. It is not the system `RenameButton`, which draws no icon in a title menu: every item of the menu has an icon (owner feedback 2026-12-18). A plain button in the title menu cannot start the in-place title editing of `.navigationTitle($name)`, which only `RenameButton` reaches, so the name is typed in an alert.
- The menu has no Invite People…: it pushed the same screen as People and Settings, so two items did one thing (owner feedback 2026-12-18). Invite People is the last row of the people in People and Settings, and the notice "Invite friends to this plan" opens it (§5.14).
- Who Owes Whom and the unread dot arrive with Who Owes Whom (§5.18) and Activity (§5.17).
- A plan's subtitle shows "6 people" once its member list has loaded; the tab loads the member lists of your active plans when it appears, so the menu rarely shows the Comiket alone.
- **Archived Plans** (shown when there are archived plans or unsent copies) pushes a list: archived plans with "C104 · Archived Aug 14", then, under "Unsent Changes", copies of changes that could not be sent before a plan went away, each with **Save a Copy** (§5.19). Opening an archived plan shows the Plan screen read-only with the notice "Archived. Only Mika can reopen it." / 「アーカイブ済み。再開できるのはMikaだけです。」, or for the owner "Archived. You can reopen it." with **Reopen** (`reopenPlan`). Empty circles there read "Nothing wanted yet" without Add an Item. Its title menu holds only that plan's actions.

### 5.12 People and Settings

Push from the people button or the title menu. Inline title "People and Settings" / 「メンバーと設定」. List, inset grouped (dx Rule 3):

1. **Plan**: "Name" `LabeledContent` (rename is in the title menu); "Comiket" `LabeledContent` "C104 · Aug 11–12" / 「C104・8月11–12日」.
2. **People · 6** / 「メンバー・6人」, only people (owner feedback 2026-12-18: the link rows above them pushed the people down):
   - One row per active member, each a `NavigationLink` → Person page (yours → Your wants): 32 pt face, name `.body`, `.footnote` secondary "Owner" / 「オーナー」 or "Joined Aug 2" / 「8月2日に参加」, trailing "You" / 「自分」 for you. The owner can swipe a member's row to **Remove…** (the same confirmation as the Person page).
   - "Removed · 1" / 「外したメンバー・1」 (owner only, when any) → list "Removed" with "Removed on Aug 9" under each name and **Add Back** / 「戻す」 (`reinstateMember`, store L1286); footer "A person you add back sees the plan again and can edit it."
   - Last, while the plan is active: **Invite People…** / 「メンバーを招待…」 (`person.badge.plus`, accent text), a `NavigationLink` to Invite People (§5.14). No footer.
3. **Notifications** / 「通知」: `Picker(.menu)` "For This Plan" / 「このプラン」: "Everything" / 「すべて」, "My Items and Decisions" / 「自分の分と決めること」, "Off" / 「オフ」 (§10, server preference). Footer: "Your inbox keeps everything either way." / 「どの設定でも受信箱にはすべて残ります。」 The section appears when the server stores the preference.
   - **Some changes didn't reach your friends** (only when the server refused a plan change, such as a rename while someone else renamed): one row per change ("Rename to “Summer run”", "Change who is in the plan"), each swiped to **Discard**; **Try Again** with the footer "Someone changed the plan at the same time." when that is why every change was refused; and **Discard All**. Archive Plan… is disabled until the list is empty.
4. **Plan Tools**: "Activity" / 「アクティビティ」 → §5.17; "Who Owes Whom" / 「精算」 → §5.18, trailing "You owe ¥4,700" / 「4,700円の支払い」; "Export as Spreadsheet" / 「表計算ファイルに書き出す」 → share sheet with a CSV (§5.12.1); "Import Circle.ms Favorites" (when linked). Activity and Who Owes Whom appear with their screens.
5. **Leave or archive**:
   - Owner: "Archive Plan…" / 「プランをアーカイブ…」, red text → confirmation "Archive Summer run?" / 「夏コミ買い出しをアーカイブしますか？」, "Nobody can edit it, and invite links stop working. You can reopen it later." / 「誰も編集できなくなり、招待リンクも無効になります。あとで再開できます。」 → `archivePlan`.
   - Editor: "Leave Plan…" / 「プランを抜ける…」, red text → confirmation "Leave Summer run? Your wants stay in the list, and items you were buying will need a buyer." / 「夏コミ買い出しを抜けますか？欲しい物はリストに残り、買う予定だった物は買う人未定に戻ります。」 (§10). Until the server has Leave Plan, an editor's People and Settings has no last section.
   - No footer: a sync line under the red Archive button read as part of the archive (owner feedback 2026-12-18).
- Footer of Plan Tools: nothing while the plan is in sync; after that, "Shows the plan as of 10:48" / 「10:48時点のプランを表示しています」, the moment it stopped being in sync in this launch; offline before any sync, the Plan screen's sync text.
- Confirmations here and on the Person page are alerts (Decision 72): Remove comes from a swipe, which a popover cannot point at.

#### 5.12.1 Spreadsheet export

Columns (English header row; Japanese when the app language is Japanese): Day, Hall, Space, Circle, Item, Price, Wanted by, Wanted, Buyer, Bought, Sold out. One line per want ("Aoi", 2, "Ren", 1, "no"); several buyers are joined with ", ". Price is the item's price paid, otherwise the want's own price. The file (`SharedPlanSpreadsheet.swift`) is UTF-8 with a byte order mark and CRLF line ends, so Excel and Numbers open Japanese text intact, and is named after the plan ("Summer run.csv"); client only.

### 5.13 Person page and Your wants

Push from a member row; Your wants is your own Person page, pushed from the "Your wants" row.

- Header (clear row): 72 pt face, name `.title2.bold`, "Joined Aug 2 · Owner" `.subheadline` secondary.
- Sections: "Wants · 5" / 「欲しい物・5」 (item rows in walking order under their circle rows), "Buying · 3" / 「買う物・3」 (items they claimed, bought or not, as item rows), "Money" one `LabeledContent` "You owe Aoi" "¥2,000" when non-zero, which arrives with Who Owes Whom (§5.18). Rows read from your side, as on the Plan screen, because their tick and verbs act for you. An empty section says "Nothing wanted yet" / "Not buying anything yet" ("You don't want anything yet" on Your wants).
- Owner viewing someone else: "Make Owner…" / 「オーナーにする…」 (`transferOwnership`, store L1311; confirmation explains you become an editor); "Remove from Plan…" / 「プランから外す…」 (red; `revokeMember`, store L1259). The confirmation lists their errands, one sentence per line: "Aoi's wants stay in the list. Aoi was buying 4 items; they'll need a buyer. Aoi can't open the plan anymore." / 「Aoiの欲しい物はリストに残ります。Aoiが買う予定だった4点は買う人未定に戻ります。Aoiはプランを開けなくなります。」 The errand sentence appears only when they have copies left to buy. If the person is removed while their page is open, the page closes.

### 5.14 Inviting

One link per member per plan, shared from a row you tap, on its own page.

**Invite People** / 「メンバーを招待」: pushed from the last row of the people in People and Settings and from the notice "Invite friends to this plan"; inline title, list inset grouped. First section: Share Invite Link, Link Works Until, Stop Link and Make New, with the footer "Anyone with the link can join and edit this plan." / 「リンクを知っている人は誰でも参加して編集できます。」 (or the full-plan footer). Second section, for the owner: **Stop All Invite Links…** / 「すべての招待リンクを無効にする…」 (`nosign`).

- Invite People prepares your link when it appears: it reuses the link you created for this plan if it is still in the created-invitation vault (`createdInvitations`) with at least 24 hours left; otherwise `createInvitation(planID:expiresAt:)` (store L1371) with the default expiry: the end of the day after the plan's last event day (JST), clamped to between 1 and 90 days from now; 7 days when the event dates are unknown or past.
- **Share Invite Link** is a `ShareLink` with the text "Join my Comiket plan “Summer run” on ComiNavi" / 「ComiNaviの共有プラン「夏コミ買い出し」に参加してね」 and the HTTPS link `https://cominavi.net/join/<token>`. The share sheet's preview is that same text with the ComiNavi logo. The `cominavi://` link is never the shared URL (AGENTS "Invitations and links"). The share sheet opens only from this tap.
- While the link is being created, the row shows a spinner at its trailing edge and is disabled. If creating it fails, the row says why with **Try Again**. Offline: the row reads "The link will be ready when you're online" / 「オンラインになるとリンクを作成します」, disabled.
- **Link Works Until** `Picker(.menu)`: "1 Day", "1 Week", "Until the Event Ends" (default), "30 Days", "90 Days" / 「1日」「1週間」「イベント終了まで」「30日」「90日」. Once the plan's last event day has passed, "Until the Event Ends" is not offered and "1 Week" is the default; an existing link shows the closest choice the menu offers. Choosing another value makes a new link and revokes your previous one.
- **Stop Link and Make New** revokes your link (`revokeInvitation`) and makes a new one with the same expiry. The owner's **Stop All Invite Links…** revokes every link of the plan and makes the owner a new one.
- The menu shows the choice closest to your current link's lifetime (from when it was made to when it expires), so a reused link shows how long it lasts.
- At 50 members, Share Invite Link is disabled and the section footer reads "This plan is full (50 people)." / 「このプランは満員です（50人）。」

### 5.15 Joining

One sheet, `SharedPlanJoinSheet`, in two uses. It is as tall as what it shows (a fitted detent); at large type sizes the content scrolls and the buttons stay at the bottom.

- **From a link**: the link goes to `SharedPlanInvitationInbox.receive` and the sheet opens from the app's root only once nothing else is presented (`SharedPlanPresentationGate`), because a sheet cannot open over one that is still on screen or dismissing (dx §12.2 #12). A link that arrives while the sheet is open replaces the one it shows. A link kept from an earlier launch opens the sheet at launch and after sign-in.
  - Checking: the plan layout with placeholder text, redacted.
  - Content (left-aligned): `.footnote` secondary "A plan for C104" / 「C104のプラン」; the plan name `.title2.bold`; a row with your 32 pt face, your display name and "Your name in the plan" / 「参加する名前」 (AGENTS requires the joiner's name and avatar); footer "Everyone in the plan can see what you want and edit the list." / 「メンバー全員が、あなたの欲しい物を見たりリストを編集したりできます。」 The sheet names no inviter and no member count, because the invitation preview carries only the plan's name, Comiket and expiry (§10).
  - **Join** / 「参加する」 (lime capsule) → `joinPlan(token:)`, which saves the request in the outbox with its own protected copy of the token, sends it, and waits up to 10 s for the answer ("Joining…" / 「参加中…」). The tap always ends with one of three results:
    - Joined: the sheet dismisses, `SharedPlanRouter` switches to the Shared Plans tab, and the tab selects the plan (even one for another Comiket; §4.3), with the toast "You joined Day 2 Kabe" / 「Day 2 Kabeに参加しました」.
    - No answer (offline, or a connection that does not answer in time): the sheet dismisses with the toast "You join the plan when you're back online" / 「オンラインに戻るとプランに参加します」. The request stays in the outbox. If the plan refuses it later, the Shared Plans tab shows the toast "Couldn't join the plan" / 「プランに参加できませんでした」 with the reason.
    - Refused: the sheet stays open and says why under the footer in red: "This plan is full (50 people)." / 「このプランは満員です（50人）。」, or "The owner removed you from this plan. Ask the owner to add you back." / 「このプランから外されました。オーナーに戻してもらってください。」 for someone the owner removed (no link lets that person back in; the owner's Add Back does). A link that stopped working after the sheet checked it changes the sheet to the unavailable state below. A failure to save shows in the same place.
  - A second Join for a plan this device already holds never replaces the plan's document, because your unsent changes exist only there. The sheet reads the stored plan list before it decides that you are not in the plan yet.
  - **Not Now** / 「今はしない」, **Cancel** and **OK** drop the link. A swipe down drops it only when Join was on offer (signed in, the plan shown) or the link is dead. While the link is being checked, could not be checked, or needs you to sign in first, a swipe keeps it: the link opens the sheet again at the next launch or after sign-in, and it is what offers Google sign-in to someone without Circle.ms.
  - A link with a query string or a fragment (`https://cominavi.net/join/<token>?fbclid=…`), as messengers and browsers add them, is the same invitation. The `cominavi://` form stays exact.
  - Signed out (demo data): the sheet shows the plan, "Sign in to join. The plan shows your name and picture to the people in it." and **Sign In to Join** / 「ログインして参加」, which opens Profile. The link stays in the inbox, so the sheet opens again once you are signed in.
  - Unavailable link (expired, stopped and unknown look the same; a server refusal also removes the stored copy): "This link doesn't work anymore" / 「このリンクは使えません」 — "Ask someone in the plan for a new link." / 「プランのメンバーに新しいリンクをもらってください。」 — **OK**.
  - Offline or the check failed: "Couldn't check the link" / 「リンクを確認できませんでした」 — "Check your connection and try again." — **Try Again** and **Not Now**.
  - Already a member: the sheet closes and the plan opens.
- **Join with an Invite Link** (title menu, empty tab): the same sheet starting with "Join with an Invite Link" / 「招待リンクで参加」, "When a friend invites you to their plan, they send you a link. Paste it here to join the plan." / 「友達がプランに招待すると、招待リンクが届きます。ここに貼り付けると、そのプランに参加できます。」 (owner feedback 2026-12-18: the old 「友達から届いたリンクを貼り付けてください。」 did not say what the link is for), a field "Paste an invite link" / 「招待リンクを貼り付け」 and the system **Paste** button. Paste checks the link at once; typed text is checked with **Continue** or Return. A whole chat message works, and so does a bare token. Text without a link shows "This isn't a ComiNavi invite link." under the field. A valid link moves to the plan content in the same sheet. **Cancel** leaves.

### 5.16 New Plan

Sheet, `.large`. Title "New Plan" / 「新しいプラン」. Toolbar: close (×) and **Create** / 「作成」; before iOS 26, Cancel and Create.

- A row "Plan name" / 「プラン名」 with the field beside it, placeholder "Summer run" / 「夏コミ買い出し」, focused. The label sits beside the field so the example name does not read as a name already filled in.
- `LabeledContent` "Comiket" "C104 · Aug 11–12" (the open catalog's; not editable here).
- Footer: "You can invite friends next." / 「このあと友達を招待できます。」
- **Create** → `createPlan(name:comiketNo:)`. It needs the network (the server makes the document root); offline, Create is disabled and the footer reads "Creating a plan needs a connection." / 「プランの作成には接続が必要です。」 At the 50-plan limit (`createAvailability`): "You have 50 active plans for C104. Archive one to make another." / 「C104の有効なプランが50個あります。新しく作るにはどれかをアーカイブしてください。」 Other failures show in the footer in red.
- If the connection drops after Create, the request stays in the outbox: the sheet closes with the toast "The plan is made when you're back online" and the plan appears when it is sent.
- On success the new plan opens with the Invite notice row and the empty state.

### 5.17 Activity

Push from the latest-activity row or People and Settings. It is the Profile inbox (`refreshNotifications`, `loadMoreNotifications`, store L1089-1134) filtered to this plan and **grouped**.

- Sections by day: "Today" / 「今日」, "Yesterday" / 「昨日」, then dates.
- Row (a `NavigationLink`, with chevron): actor's 28 pt face, text `.subheadline` with the actor's name in `.semibold`, a second line `.footnote` secondary with the circle and space, time trailing `.footnote` secondary. Unread: an 8 pt dot in the accent text colour (olive light, lime dark) leading the time, and VoiceOver "Unread". A "For you" / 「自分の分」 capsule (`.caption2.semibold`) under the time when the event touched your wants or your errands, so it never splits the sentence or the place line. The sentence is one text and wraps as one. At accessibility sizes the time and the capsule move under the text.
- Tap → Circle screen; a single-item group opens its Item sheet too; a decision opens the Decide sheet. Rows are marked read when they have been on screen for a second, by the group's event-ID range (batched `markNotificationRead`).
- Pull to refresh.
- Your own changes are not listed: the server never sends an event to the person who made it, and Activity reads only the inbox.
- A "Your choice needed" line stays while the question is open and drops out once it is settled.
- The Plan screen's latest-activity row (§5.2) shows the newest group that is not a question, from the last 24 hours; open questions are already counted by the decide notice above it.

**Where a line opens.** A group opens the Item sheet when all its events are about one item, even across several wants of it; the Circle screen when they span items of one circle; the Decide sheet for an open question. A line that spans circles opens the first of them.

**Grouping rule.** Walking newest first, an event joins the current group when it has the same plan, actor, family (below) and circle (families "want" and "circle" may span circles), and is within 10 minutes of the group's newest event. Decisions are never grouped. When a group contains both "buying" and "bought" events for the same items, the row describes the final state. Counts distinguish items from copies ("新刊セット ×3", "3 items"). Each event's quantity is the change from the previous assignment on the same path (from the local ledger), because event payloads carry absolute values (`server` L600-615). Names come from the document by need ID, including removed wants, whose tombstones keep `itemName`.

| Family | Operations | Example (EN) | Example (JA) |
|---|---|---|---|
| want | `need.create`, `need.wanted_quantity`, `need.delete` by the wanter | "Aoi added 3 wants at 3 circles" | 「Aoiが3サークルで3点追加」 |
| removed | `need.delete` by someone else | "Mika removed Aoi's 新刊セット" | 「MikaがAoiの新刊セットを削除」 |
| buying | allocation raised, buyer = actor | "Ren will buy 3 items at QP:flapper" | 「RenがQP:flapperで3点買う予定」 |
| put on list | allocation raised, buyer ≠ actor | "Mika put 新刊 on Ren's list" | 「Mikaが新刊をRenの買う物にした」 |
| stopped | allocation lowered by the buyer | "Mika stopped buying 3 items at QP:flapper" | 「MikaがQP:flapperの3点を買うのをやめた」 |
| took over | allocation moved by a Bought or Buy It Instead | "Mika bought 新刊 instead of Ren" | 「RenのかわりにMikaが新刊を買えた」 |
| bought | `need.fulfilled_quantity` raised | "Ren bought 新刊セット ×3 at QP:flapper (1 for you)" | 「RenがQP:flapperで新刊セット×3を買えた（自分の分1）」 |
| corrected | `need.fulfilled_quantity` lowered | "Hina corrected 新刊セット to 2 bought" | 「Hinaが新刊セットの買えた数を2に修正」 |
| sold out | `so1.*`, `memberOutcome` | "Ren marked ボードゲーム sold out" | 「Renがボードゲームを完売にした」 |
| price | `pp.*` | "Ren added the price of 新刊セット: ¥3,000" | 「Renが新刊セットの価格を入力：3,000円」 |
| circle | `circle.presence` | "Aoi added 4 circles" | 「Aoiが4サークルを追加」 |
| notes | `circle.memo.splice` | "Hina edited the notes for 636GAMES" | 「Hinaが636GAMESのメモを編集」 |
| decided | `*.resolve_parent`, a write that closes a disagreement, automatic resolutions | "Sora decided: Ren buys it"; "Combined two copies of QP:flapper" | 「Soraが決定：Renが買う」 |
| needs decision | `shared_plan.conflict` still open | "Your choice needed: 新作カードゲーム" | 「選んでください：新作カードゲーム」 |

**Pushes** are coalesced and name the item on the server (§10): "Ren bought 新刊セット ×3 at QP:flapper (1 for you)", one per actor, circle and short window, with `thread-id` per plan. The client sets nothing that would hide inbox history.

### 5.18 Who Owes Whom

Push from People and Settings or the after-event notice. Arithmetic plus one device-only mark.

- For each pair of members, net = Σ (price × copies) over wants where one is the wanter and the other bought those copies (attributed by the ledger, §3.2). Members who left are included, marked "(left)". Price = the item's price paid if recorded (§3.5), otherwise that want's own `unitPrice`.
- Section "You" / 「自分」: rows "You owe Ren" / 「Renに払う」 "¥3,000"; "Aoi owes you" / 「Aoiから受け取る」 "¥2,000"; each pushes its item breakdown and has a **Paid** / 「支払済み」 toggle stored on this iPhone only. Section "Everyone else" / 「他のメンバー」 for other pairs.
- Row "3 bought items have no price" / 「価格のない買えた物が3点」 → a list of those items, each with **Add Price**.
- A want whose bought count is an open question (§3.6, two people recorded buying at the same moment) counts as unclear until someone answers, even when only one of them had claimed it.
- Footer: the items left out and why: "Left out: 1 item whose buyer is unclear. Paid marks are only on this iPhone." / 「含まないもの：買った人がはっきりしない1点。支払済みの印はこのiPhoneだけに保存されます。」
- Toolbar: **Share Summary** / 「まとめを共有」, a `ShareLink` with plain text for LINE or Discord ("Summer run · who owes whom\nMika → Ren ¥3,000\nAoi → Mika ¥2,000").

### 5.19 Unsent changes (recovery)

Push from the notice row "Some changes didn't reach your friends" (§5.2.4), which also shows at the local edit limit. Title "Changes Not Shared" / 「共有できなかった変更」. An inset grouped list.

- **What happened**, with the support code under it ("Support code: SP-SC-001" / 「サポートコード：SP-SC-001」) when the server gave one:
  - Refused: "These changes couldn't be sent to the plan. Your copy on this iPhone still has them." / 「この変更はプランに送信できませんでした。このiPhoneのコピーには残っています。」
  - No longer an editor: "You can no longer edit this plan, so these changes can't be sent. Export a copy to keep them." / 「このプランを編集できなくなったため、変更を送信できません。残すにはコピーを書き出してください。」
  - Cannot be matched: "This iPhone's copy of the plan can't be matched with everyone else's. Export a copy to keep your changes." / 「このiPhoneのプランを、ほかのメンバーのプランと合わせられません。変更を残すにはコピーを書き出してください。」
  - Local edit limit (1,000 unacknowledged operations): "This iPhone has 1,000 changes waiting. Connect to send them before making more." / 「送信待ちの変更が1,000件あります。続けるには接続して送信してください。」
  - Nothing unsent any more (the screen reached just as Try Again finished): "Everything on this iPhone was sent to the plan." / 「このiPhoneの変更はすべてプランに送信されました。」, with no actions.
- "3 changes waiting" / 「送信待ちの変更：3件」 when any are pending.
- **Try Again** / 「もう一度送る」 (`arrow.clockwise`, a progress view while it runs) → `rebaseUnsyncedContent(planID:now:)`. **Export a Copy** / 「コピーを書き出す」 (`square.and.arrow.up`) → a `ShareLink` of the store's recovery document as a JSON file named "Summer Run – my changes" / 「Summer Run 自分の変更」; a failure to build it shows in the section footer. Try Again appears only when the store can rebuild this copy.
- **Discard My Changes…** / 「自分の変更を破棄…」 (red, its own section; confirmation "Discard your changes?" / 「自分の変更を破棄しますか？」 with "The plan on this iPhone goes back to what everyone else sees. Export a copy first if you might need them." and **Discard Changes**) → `discardUnsyncedContentAndRebootstrap(planID:)`.
- The screen closes by itself once nothing is unsent, and the notice goes with it at once, even while the board waits for the member list of the fresh sync session that Try Again starts; the other notices are decided again when the board is back.

### 5.20 Map

Out of this document's scope except for the hooks the plan needs. The Map shows the plan the tab shows (§4.3) when it is an active plan for the open catalog's Comiket.

- Plan circles keep their green fill and add a glyph for their state, centred in the space and scaled with the map, in both the campus and the hall renderers: `bag` (you're buying something unbought here), `circle.dashed` (something here needs a buyer), `checkmark` (everything wanted here is bought), `xmark` (the circle, or everything still wanted, is sold out). No glyph when there is nothing to tell (no wants yet, or others are buying everything unbought). Never colour alone.
- The circle sheet adds a card per plan circle in the selected space, after the circle cards: the state glyph, the plan's name `.footnote` secondary (prefixed with the circle's name when both circles of the space are in the plan), "2 items wanted here · You're buying 1" / 「ここで2点・自分が1点買う」 `.subheadline`, and **Open in Plan** / 「プランで開く」 (bordered capsule, small) under it, which closes the sheet and lands on the Circle screen.
- On event days the next-circle accessory (§5.5) shows over the Map tab too.

### 5.21 iPad and landscape

- **Wide screens (iPad, iPhone landscape)**: lists cap their sections at 680 pt, centred, by widening the section insets; bottom capsules are at most 420 pt wide, centred. The Circle screen pushes as on iPhone.
- **Sheets**: the item, decide and join sheets are form sheets (`.presentationSizing(.form)`), where detents do not apply on iPad; in compact height (iPhone landscape) they open at `.large`.
- **Compact height (iPhone landscape)**: the lens chips become the list's first row and scroll away (§5.2.3); the iOS 18 accessory bar is not attached.

---

## 6. Accessibility

- **Targets**: every chip, verb, tick and row is at least 44 pt in hit area; visible capsules are 26–34 pt inside a 44 pt frame with `contentShape(.rect)`; interactive bands in a row never overlap (§5.3.1). Checked with Accessibility Inspector.
- **Colour**: no state is colour-only. States have a glyph and words; people have faces and names. Status glyph colours: bought = accent text colour (olive `#4F6B00` light 6.1:1, lime dark); decision = orange `#B45309` (5.0:1); others primary or secondary.
- **VoiceOver**: item rows as in §5.3.5. A notice or line row (§5.2.4) is one button whose label is its sentence; its glyph is hidden. Day and hall headers have `.isHeader`. Lens chips report `.isSelected` and their counts. The people button is one element. Toasts are announced (`AccessibilityNotification.Announcement`) and stay until dismissed while VoiceOver or Switch Control runs. Remote changes are announced politely only for events that touch your wants or your errands ("Ren bought your 新刊セット").
- **Dynamic Type**: checked from xSmall to accessibility5.
  - Item row: "Wanted by" goes on its own line and the chips wrap under it (the custom `Layout`), a chip never wider than the card; the verb moves under the status line (above the default size, whenever the two would crowd, §5.3.1); the price moves under the name.
  - Circle row: the cut thumbnail hides; the name wraps. Above the default size the pill and count move under the space line when it would not fit beside them.
  - Lens chips: capped at `.accessibility1` with the large content viewer; at accessibility sizes the chip row scrolls away with the list.
- **Screenshot matrix**: 375 and 402 pt, English and Japanese, default size and accessibility3, light and dark, for every screen in §5.
- **Reduce Motion**: the remote-change highlight becomes a 0.2 s opacity fade; number rolls become crossfades; symbol bounces are off.
- **Increase Contrast**: chip tints rise from 12% to 20%; hairlines 1 pt; the bordered buttons follow the system.

## 7. Motion and live updates

The rule for this tab: **what you tap changes at once, what others do arrives without moving what you are reading, and letting go never re-lays out anything.**

### 7.1 Your own taps

- Optimistic: the row updates in the same frame as the tap (local document write, §8.1), never after a network round trip.
- The status line's words swap at once (`.contentTransition(.identity)`); only digits roll (`.numericText` on the digit `Text`, dx §5.2 rule). The verb button's label swaps at once; its fill does not animate.
- The tick: `checkmark.circle.fill` plays `.symbolEffect(.bounce)` once; haptic `.success`. I'll Buy and Me Too: haptic `.selection`.
- Undo toast slides up from the bottom (spring 0.35 s, bounce 0.2), sits above the tab bar and the accessory, never over a bottom capsule. It is a capsule with the message (up to two lines) and Undo beside it; at accessibility sizes the message takes the full width for up to four lines and Undo sits under it, trailing, in a rounded rectangle (28 pt). Undo never wraps inside its word. When it goes, its place keeps taking taps for its slide out and about 300 ms more (650 ms in all), so a tap meant for Undo never lands on Me Too or a tick in the row underneath.

### 7.2 Changes from others

- A changed row gets a neutral highlight (`Color.primary.opacity(0.06)`) that fades to 0 over 1.6 s ease-out. Nothing else about the row moves.
- VoiceOver's label for the row appends " · just now" / 「・たった今」 for 10 s ("Ren is buying · just now"). The visible status line does not, so its width and height never change when a friend acts.
- Counts in the lens chips and day headers roll.

### 7.3 Rows that appear or disappear

- **Inserted** in or below the visible area: the diffable update inside a 0.5 s spring (`DXMotion.smooth`-equivalent); rows below glide down; the new row gets the highlight. Never an `if` with a move transition inside a row (dx §12.2 #16).
- **Inserted above** the first visible row: applied without animation, and the update adds the inserted height to `contentOffset` in the same pass, so the first visible row keeps its position on screen. A UI test puts row N at the top, inserts a circle above it remotely, and asserts row N's `minY` moves by less than 0.5 pt.
- **Removed by someone else** while visible: the board keeps a pending removal (item key, actor, deadline 2 s, §9.1); the row's status reads "Removed by Aoi" / 「Aoiが削除」 with its verbs, tick and Me Too disabled, then the row is deleted with the same spring.

### 7.4 Things that never animate or move

- A state change never reorders rows (§3.7).
- A row that stops matching the selected lens stays in place at full strength, its status current, until you change lens or leave the screen; then the list is rebuilt without animation. This is Mail's "unread" behaviour: tapping I'll Buy in Needs a Buyer does not make the row vanish under your finger.
- Changing lens swaps the list at once; only the chip highlight slides.
- Sync state, notices and the latest-activity row never change the height of anything while the screen is visible (§5.2.2, §5.2.4).

## 8. States

### 8.1 Editing offline, and when editing is not possible

A member can edit offline once this device holds the plan's offline edit permission, which it receives during a connected session (`offlineMutationAuthority`, store L1983-2008). Then every content action commits to the local document at once and sends later, also after a launch with no network: a claim that names you needs no member list, because holding the permission makes you a member, and the last complete member list is kept on the device and stands at launch until a fresh one arrives, so claims for other people and the board's names work too. The server checks every named buyer again when the edits arrive.

When editing is not possible, verbs, ticks and Me Too are off, and the reason shows as a notice row (decided on appear), in the subtitle, above the Item sheet's capsule, and as a toast when an off control is tapped (§5.3.1):

| Cause | Text |
|---|---|
| This device has never connected since joining | "Connect once to start editing" / 「編集を始めるには一度接続してください」 |
| Unsent changes in recovery | "Share or discard your earlier changes first" / 「先に、前の変更を共有するか破棄してください」 |
| 1,000 unsent changes | "Connect to send 1,000 waiting changes" / 「送信待ちの1,000件を送るには接続してください」 |
| Archived plan | "Archived. Only Mika can reopen it." |
| A circle being combined (§3.6) | Nothing in the row: the status stays and the controls are dimmed. A tap or the Item sheet says "This circle is being combined. Try again in a moment." / 「このサークルはまとめている途中です。少し待ってからもう一度お試しください。」 |

Your own claims and purchases carry the `clock` glyph (§5.3.3) only while offline or after 5 seconds without an acknowledgement. The item sheet has no unsent line; the Unsent Changes screen (§5.19) still recovers changes that the server refuses.

### 8.2 Sync text

Shown in the navigation subtitle (iOS 26), the iOS 18 sync glyph's popover, and the People and Settings footer.

| Transport state (`SharedPlanWebSocketTransport.swift:337-351`) | Text | Glyph (iOS 18 toolbar) |
|---|---|---|
| synchronized, or changes pending for less than 3 s | "C104 · 6 people" | none |
| connected, changes pending for 3 s or more | "Saving…" / 「保存中…」 | none |
| connecting for the first time in a session, for less than 5 s | "C104 · 6 people": opening a plan is not "Offline" | none |
| reconnecting, or connecting after a failed attempt or for 5 s or more, with pending changes | "Offline · 3 changes will send later" / 「オフライン・3件の変更はあとで送信」 | `icloud.slash` |
| the same, nothing pending | "Offline" / 「オフライン」 | `icloud.slash` |
| quarantined | "Some changes didn't reach your friends" / 「一部の変更がメンバーに届いていません」 | `exclamationmark.icloud` |

### 8.3 Errors

| Error | Where | Text |
|---|---|---|
| Plan list refresh failed | Pull to refresh ends; a toast | "Couldn't refresh. Your plans on this iPhone still work." / 「更新できませんでした。このiPhoneのプランは使えます。」 |
| Removed from the plan | Sheets dismiss and the stack pops to the root first; then a full-screen state in the plan's place | "You're no longer in Summer run" / 「夏コミ買い出しのメンバーではなくなりました」 + "Unsent changes on this iPhone can be exported." + **Export a Copy** |
| Archived while open | Read-only, notice row | "Mika archived this plan." / 「Mikaがこのプランをアーカイブしました。」 |
| Document limit (`plan_document_limit`, `plan_compaction_required`) | Toast and notice row | "This plan is too large to add more. Remove old items or start a new plan." |
| A batch stopped part way (§3.4) | Toast | "2 items weren't recorded: 既刊セット, アクスタ. Try again." |

---

## 9. Engineering requirements (client)

These are needed for the design to behave as described. None changes the wire protocol or the schema.

1. **Synchronous read model.** A `SharedPlanBoard` value per plan, derived from the store's document snapshot and member list: circles in walking order, items (§3.1), wants and buyers with active-member filtering (§3.2), status (§3.3), marks (§3.5), open decisions (§3.6), member colours (§3.8), lens membership and counts, and pending removals (item key, actor, deadline, §7.3). Circles in a parent conflict project the union of active wants across every candidate root (read each object from `getAll`, `document` L686-720), not only the Automerge winner, and wants that are the subject of an open removal-versus-edit conflict stay projected with status rule 1. Rebuilt per circle when that circle's content changes, keyed by document heads. It replaces the async `editorSnapshot` → `SharedPlanEditorModel` copy chain.
2. **No socket restart per edit.** An edit wakes the open sync session (`localChangesAvailable`), which sends the next incremental sync message on the live socket; the peer sync state is kept. The document applies mutations to the live Automerge document, not a clone, persists once, and on a failed persist rolls back to the heads it had before. While a persist is running, sync frames are neither generated nor received, so nothing unpersisted leaves the device.
3. **Atomic-looking batches.** One store entry point (`SharedPlanStore.perform(_:planID:)`) takes a verb's write plan, validates every operation (circle present and not being combined, every named buyer other than you an active member, the circle's communication fields within 64, the local edit budget against the batch size) before the first commit, commits each as its own Automerge change and operation record, persists once, wakes the sync session once, and returns how many committed and the Undo record for exactly those (§3.4). The verbs' write plans are pure functions of the board (`SharedPlanWritePlanner`), with their own errors for the checks a person can act on.
4. **Automatic resolver.** A store component that watches the conflict inventory, settles the automatic cases of §3.6 when this device authored the candidate with the greatest change hash, and surfaces the rest as decisions; 10 minutes after this device first saw an automatic case in sync, a time kept across launches, an unsettled one surfaces as a one-tap decision.
5. **Plan-wide socket.** Keep the selected plan's sync running while the Shared Plans tab is visible and, on event days (each catalog day in the venue's time zone), while the app is in the foreground on any tab, so friends' changes arrive before the tab is opened. These are counted holds (`holdSync(planID:)`) tied to a view task's lifetime; a screen's own start and stop leave a hold in place, so closing a pushed screen never ends the session.
6. **Notification taps.** `userNotificationCenter(_:didReceive:)` reads the server's `cominavi` payload (`version` 1, `kind` "sharedPlanEvent", `planID`, `eventID`) and asks the Shared Plans router for that event. The tab selects the plan, finds the event in the inbox (refreshing it when it is not there yet) and opens what an Activity line for it would open (§5.17): the circle, its item or its question; a question settled since opens its circle.
7. **Undo.** Each verb records the registers it wrote with their previous values; Undo performs compare-and-write and the inverse delta for `fulfilledQuantity` (§3.4); deletions undo by reactivation. The same closure is registered with the window's `UndoManager`.
8. **Notes saving.** `SharedPlanMemoDraft` stores the base text: the note when this round of editing began. A commit moves the base→draft change through what changed since (a scalar diff of the base and the current note) and writes one splice, so concurrent text from others survives: text they inserted inside the range you replaced stays, after yours, and text both of you added at one place goes theirs first (`SharedPlanMemoMerge`). Typing that continues while a save is in flight starts again from the saved text. A draft from an older build has no base and replaces the text. Commit after 5 s idle, on focus loss, on leaving the screen and on backgrounding; never while the field has marked text (`markedTextRange != nil`, Japanese input). The idle timer is a cancellable `Task.sleep(for: .seconds(5))`.
9. **Seeded fixtures.** Two DEBUG scenarios in the scenario layer (`docs/agent-debugging.md`) with this document's sample data (six members, Day 1 and Day 2 circles, every item status, one over-claimed want, one double-bought want, one circle added twice, one sold-out circle, and a claim by Kai, who left the plan): `-cominavi-scenario summer-run`, which edits through the scenario server's real sync session, `summer-run-unsent`, whose server refuses the first sync frame as an invalid change (support code SP-SC-001) so the Unsent Changes flow (§5.19) can be seen and Try Again then succeeds, and `summer-run-no-lease`, whose sync socket is refused, so the device never receives the offline edit permission and the disabled-editing state (§8.1) is visible. Friends' scripted edits to the plan play with `-cominavi-scenario-peers step` or `live`. They replace `SharedPlanPurchaseUITestSurface` and `SharedPlanListUITestSurface`.
10. **Tests.** Item key vectors (§3.1); status table cases (§3.3); Bought fill order and takeover writes (§3.4); Count Both arithmetic (§3.6); contrast pairs (§5, §3.8); UI tests for row button isolation (§5.3.1) and scroll anchoring (§7.3).
11. **Deletions.** The old screens, `SharedPlanManagementScreen` (dead), the `viewer` role, the "needs review" state, `SharedPlanPurchaseStageBar`, the three-colour legend, `SharedPlanCircleResolver`, the purchase preset chip row and the `SharedPlanProjectionSource` protocol.

## 10. Server changes

The document format and validator are unchanged. v1 needs these changes to membership and notification delivery, all in `/Users/galvin/repos/cominavi/server`:

| Change | Why | Status |
|---|---|---|
| **Coalesced, item-named pushes**: per plan, actor and circle in a short window; alert text from `loc-args` with the item and circle names resolved from the document; APNs `thread-id` per plan | A six-item checkout must not send six generic "Purchase progress updated" pushes, or people turn notifications off on day one and miss "Ren bought yours". A Notification Service Extension cannot drop a push without Apple's filtering entitlement. | v1 |
| **Per-plan notification level** per member: Everything / My Items and Decisions / Off | Mute a busy plan while keeping "bought yours" and decisions. | v1 |
| **Leave a plan** (`DELETE /plans/:id/members/me`, or self-revoke for editors in `setPlanMemberRevoked`) | A member who joined by mistake must be able to leave. | v1 |
| **Invitation preview** gains the inviter's name and avatar and the active member count | A forwarded link must show that it is your friends' plan (§5.15). Without it the Join sheet shows only the plan name and Comiket. | v1 |
| **Delayed alerts for automatically settled conflicts**: equal-value conflicts, parent conflicts with nothing overlapping, and removed-while-edited conflicts alert only if still open after 2 minutes; every event stays in the inbox | Without it every member gets an immediate "needs a decision" push for something that settles itself in seconds. Needs the AGENTS change in §11. | v1 |
| `need.buyer_fulfilled` (needID, buyerUserID, quantity) | Per-buyer counts stored in the document instead of derived from the ledger (§3.2). Waits until real use shows the ledger is not enough. | later |
| Presence frames on the plan WebSocket (ephemeral) | "Aoi is at East A04a now". | later |

## 11. AGENTS.md changes this design needs

1. In "Shared Plans", replace "conflicts bypass routine throttling and alert immediately" with: "Conflicts that need a person alert immediately. Conflicts that a client settles automatically (equal values; the same circle or need created twice with nothing overlapping; removed while edited, under the rules of the Shared Plans design) alert only if still open after two minutes. Every event stays in the inbox."
2. Add to "Shared Plans": "A client may settle a conflict automatically only where no purchase can be lost or duplicated. It does so with the same explicit operation a person would send, from one designated device, and the activity says what was done."

Badge placement and Leave Plan need no AGENTS change: AGENTS keeps the inbox in Profile and does not forbid leaving.

## 12. Decisions

1. **An item is every want with the same normalized name at one circle, split by price only when prices differ.** The data stores one need per requester and the server requires the requester to be the actor for `need.create`, so grouping on the client gives "several people want it" with no schema change. Different prices usually mean different things, and buying two copies of the wrong book is worse than two rows for one thing.
2. **The item key is specified exactly and locked by test vectors.** Sold-out and price keys are hashes of it, so two app versions that normalized differently would lose each other's marks.
3. **Each want has one buyer.** One buyer per whole item breaks per-person limits (「お一人様1部」), where Aoi's and Ren's copies need different people, and a buyer per quantity produced sentences nobody could read ("Got 1 of 3 · 2 have no buyer"). A split arises only when a want grows and someone else takes the rest, and it is shown with both names.
4. **An item row has five statuses: needs a decision, sold out, bought, buying, needs a buyer.** Each is a short sentence about people that fits one line at 375 pt.
5. **Faces never do anything in rows.** Changing purchase state by tapping a face is the original complaint. The only tappable faces are the toolbar people button, which follows Apple's collaboration button and has a labelled twin in the title menu. Quantity and "remove my want" live in the item sheet's labelled stepper.
6. **The wanters line has faces and names but no label; the status line starts with a glyph, so faces mean only "wants".** ×N appears only from 2, because most wants are one copy. The "Wanted by" label and the tinted chips made the card busy (owner feedback 2026-12-18); the status line under the faces names the buyers, so the faces need no word.
7. **The tick is the one way to record a purchase, on every screen and day.** It is Reminders' pattern, it replaces both a per-row "Got It" and a checkout sheet, and it records only what you tick, so nothing is reported bought by default.
8. **Ticking an item someone else is buying asks first; Bought fills your own claims, then unclaimed wants, then others' claims only after that confirmation.** A single tap never takes a claim from a friend, and your own errands are never left looking unbought.
9. **There is no checkout sheet.** Two ways to record purchases on one screen confused which one counted, and its defaults recorded things nobody bought. A count dialog covers buying several copies at once.
10. **On event days a next-circle accessory sits at the thumb on every tab.** "What next, where" is the day's first question, and the answer belongs above the tab bar, including on the Map. "Later" is personal and stored on the device.
11. **Lenses are All, To Buy and Needs a Buyer; the default is always All; your own wants are a row.** Three chips fit at 375 pt in both languages; "I'm Getting" and "For Me" read as synonyms; a default that silently filters on event days hid the group's list.
12. **A circle is a real row with a chevron, first in its section.** People do not tap section headers, and the row gets highlight, swipe and context menu.
13. **Full-width ASCII in circle and item names displays half-width.** "Ｑ Ｐ ： ｆ ｌ ａ ｐ ｐ ｅ ｒ" looks broken in a proportional UI font; the data is untouched.
14. **Sold out and price paid are one key per item; circle-wide sold out is `memberOutcome` "unavailable".** The circle holds 64 fields that are never freed, so per-reporter keys would run out at busy circles; reporter and time come from the ledger.
15. **Skip and Try Later are not plan data.** A shared "Skipping" pill did not say whose decision it was; "I Can't Get My Items Here" releases your claims, which is the shared fact, and "Later" in the accessory is personal.
16. **Bought counts are not stored per reporter in `communicationState`.** The field budget cannot afford a key per item per buyer, the operation ledger already says who recorded each copy, and with one buyer per want two people recording the same want at once is a real double purchase that the group should see.
17. **Bought copies are attributed from the operation ledger; `need.buyer_fulfilled` waits.** Each tick is an operation with an actor and a change, so a split want's copies belong to whoever ticked them without a schema change; the server operation waits until real use shows the ledger is not enough.
18. **Disagreements that cannot lose or duplicate a purchase settle automatically; everything else is a question.** Equal values, the same circle added twice by two friends, and removals racing a purchase are not choices anyone meant to make. One designated device sends the same explicit operation a person would, and the activity says so with Undo.
19. **A want claimed by two buyers is a decision.** Each buyer writes a different allocation key, so neither Automerge nor the server reports it; without a derived state both people buy.
20. **"Count Both" adds each person's change to the common base.** Absolute values from the same base hide a purchase when something was already bought.
21. **Undo never overwrites a later change.** It writes a register back only if it still holds what the action wrote, applies an inverse delta to bought counts, and reactivates a removed want with its buyers.
22. **Only the wanter changes their own quantity, name and price.** The server lets the requester re-create their need with new details and keeps its buyers, so a typo is fixable at any time; others ask in person.
23. **Claims by members who left count for nothing.** The server rejects allocation writes for them, so their claims could otherwise never be cleared and those items would never be bought.
24. **Wants with anything bought cannot be removed.** The buyer would hold an item nobody owes for.
25. **"Put on Aoi's List", not "Ask".** It assigns at once with no acceptance step, and AGENTS forbids a request-and-claim workflow; the name says what happens.
26. **Batches are validated before their first commit.** Each operation is its own change on the wire, so a failure part way would otherwise leave half a purchase recorded.
27. **The Plan and Circle screens are a `UICollectionView` list.** SwiftUI `List` cannot keep the first visible row still when rows insert above or choose its insertion animation; the collection view can, and keeps system swipe actions and context menus. Settings-style screens stay SwiftUI.
28. **Row controls are siblings of the tap target, each in its own 44 pt band.** Buttons nested in a button's label misfire, and overlapping bands made Me Too and the verb steal each other's taps. The row is about 124 pt.
29. **Nothing dims.** Dimmed rows read as disabled; a row that left the lens keeps full strength and its current status; remote changes get a neutral highlight, since nobody memorises member colours.
30. **Sync state never changes layout.** iOS 18 shows a fixed-size toolbar glyph, iOS 26 the subtitle, and "Saving…" appears only after 3 s, so connectivity flapping at Big Sight does not jump the list.
31. **Notices and the latest-activity row are decided on appear, except the unsent notice, which is also decided when unsent changes appear; day and hall headers are their own sections.** Rows inserted above what you read, and headers that re-compose when a new first circle arrives, are the re-layout the owner rejects. Unsent changes are the one state whose notice must not wait for the next visit: changes are kept only on this iPhone until someone acts.
32. **The tab bar stays visible on the Circle screen.** A tab bar that hides on push snaps back after an interactive back swipe; with ticks on rows, no bottom bar is needed.
33. **Swipe actions and context menus mirror visible controls.** They speed up people who know them and are never the only way to do anything.
34. **The title menu holds plan switching and the plan's actions; the people button is a shortcut.** It is the system's document-actions menu, and Invite and Who Owes Whom had been reachable only through unlabelled faces.
35. **One invite link per member per plan, shared from a `ShareLink` row.** A share sheet that opens by itself is modal UI nobody asked for; one link with "Stop Link and Make New" removes the Invite Links page.
36. **The Join sheet shows who invited you and how many people are in the plan.** A forwarded link must look like your friends' plan.
37. **Adding circles is one selection list; adding one circle goes straight to Add an Item.** Three interaction models in one sheet were confusing, and a want is what friends need to see; circles added without items say "Nothing wanted yet".
38. **Presets insert the Japanese term and a space and keep the field focused; their label shows the meaning.** Generic names are where wrong merges happen, so a title can follow; "アクスタ" alone means nothing to English, Chinese or Korean users. A one-tap add from a preset would make those merges easy.
39. **Similar items are matched loosely and listed last in Add an Item.** "新刊セット" and "新刊 セット" must meet, and a section that grows at the bottom never pushes a field under your finger.
40. **Money uses the price paid, lists what it leaves out, and shares as text; Paid marks stay on the device.** Prices are usually unknown before the event, totals that silently drop items are wrong, and there is no plan field for settlement.
41. **Notes merge against their base and commit after 5 s idle, never mid-conversion.** Diffing against the current text deleted friends' concurrent text, and a 2 s commit fired during Japanese input pauses.
42. **v1 ships five server changes to delivery and membership.** Coalesced item-named pushes, a per-plan level, Leave Plan, a richer invitation preview and delayed alerts for self-settling conflicts are what make notifications bearable and joining trustworthy; none touches the document format.
43. **The Shared Plans tab carries the badge for plan events; the inbox stays in Profile.** "Ren bought yours" should lead to the plan in one tap; AGENTS assigns the inbox, not the badge.
44. **Member colours are eight well-separated hues; colliding initials get two-letter monograms.** Indigo and blue were indistinguishable at 20 pt.
45. **iPad and landscape are specified, not turned off.** The project ships both, and the Map benefits from landscape.
46. **Every lime fill carries a near-black label; the app tint, which iOS 26 confirm buttons take, is olive.** White on lime is 1.8:1; close buttons stay the system's neutral glass, so only the confirming action is coloured.
47. **These designs use SF Symbols.** They follow Dynamic Type weight and Bold Text and have filled variants; if the owner keeps Lucide app-wide (architecture.md §7 item 1), `LucideIcon` maps each name at the cost of those behaviours.
48. **The verbs are I'll Buy and Bought; Japanese says 自分 throughout.** "Got It" is iOS's "OK, understood", and "I'll Get It" and "Got It" differed by two letters in the same slot.
49. **The design has no Wanter page, Decisions list, past-day page, Invite Links page, checkout sheet or circle add page.** A shared shopping list needs fewer surfaces; each of their jobs lives in the item sheet, Activity, an inline section or a row.
50. **Activity counts changes, not absolute values, and has families for stopping, taking over, correcting and removing.** Event payloads are absolute, so "Ren will buy 3" needs the previous value, and decreases had no words.
51. **Editing offline needs the plan's offline edit permission, and disabled verbs say why.** The store enforces it; pretending edits always work hid the state a new member at the venue is in.
52. **The Plan screen keeps the order of the catalog's walking route, days are sections, and today comes first.** There is no reorder operation, rows that jump are what makes a shared list feel broken, and a day picker is one more control to forget.
53. **Something removed while open stays on screen with a message.** A sheet or screen that dismisses itself loses your place and your context.
54. **Joining lands in the plan, even for another Comiket.** A plan you just joined that does not appear is the worst first impression; a notice explains the catalog mismatch.
55. **Activity is the Profile inbox, filtered to the plan and grouped.** AGENTS places the inbox in Profile; the plan shows the same events grouped by person, kind, circle and a 10-minute window.
56. **Who Owes Whom is computed.** Prices and buyers are in the data; settlement would need a field the plan does not have.
57. **The circle page opened from the plan is pushed, without plan links.** Hiding the plan links removes the circle → plan → circle loop. A page you read is a push in this app (Explore and the Map push the same page), and a push behind a chevron returns with Back where a sheet needed a close button.
58. **English buttons are Title Case; status lines are sentence case. The UI says "circle".** It is Apple's convention and the word the catalog uses.
59. **Local first.** Every content edit commits to the device's document at once; sync state is a quiet subtitle, not a blocking card.
60. **Sample data lives in the Debug scenario layer, not behind a fixture flag.** The scenario layer already signs in as Mika and runs the real store, sync session and one Automerge replica per friend offline, so concurrent edits make real conflicts; a second fixture mechanism would duplicate it.
61. **`summer-run` gets its editing permission from the sync session, and `summer-run-no-lease` refuses the socket.** Both states then come from the same server hello as in production, instead of a flag that bypasses the permission check.
62. **Notes merge by text, not by writing at the base heads.** A change written at the old heads would come from this replica on a fork, and the replica usually has later changes of its own, so Automerge would see two changes with one actor and sequence number. A diff of the base and the current note places your change among the characters friends left alone and never deletes theirs.
63. **Typing during a save continues from the saved text.** Otherwise the next save would merge the already saved change a second time.
64. **Edits apply to the live document and persist once per batch; a failure rolls back by heads.** A clone per edit copied the whole plan per tap. Holding sync frames during the persist keeps unpersisted changes on the device.
65. **The store's batch checks reuse existing errors.** The write planner refuses the same cases first, with errors a person can act on; the store's checks are a last guard against a stale board, so they need no new strings.
66. **Bought takes, from each want, no more than the part that step covers.** A want can appear in two steps (your claim, then its unclaimed rest); capping each step keeps a copy from being counted twice.
67. **A correction downward takes back the newest claim's copies first.** It mirrors the upward fill order (oldest claim first), so a mistaken tick and its correction cancel on the same person.
68. **Sold-out items that are not fully bought leave To Buy and Needs a Buyer.** Nothing there can be bought; the item stays in All with its sold-out status.
69. **A screen's start and stop of sync are not counted; plan-wide holds are.** The existing screens call start on appear and stop on disappear without pairing across navigation, while a hold lives exactly as long as the view task that took it.
70. **The Plan, Circle and Item screens live in `Features/SharedPlans/Plan`, with one `SharedPlanPlanModel` per plan kept by the tab root and one action center per presented screen.** The Plan screen, its Circle screens and its sheets read one board, so a change shows on all of them at once and a friend's change is highlighted once (§7.2). Each presented screen gets its own center, so a question or an Undo toast always shows over the screen that asked.
71. **Day and hall headers are plain list sections placed exactly like the cards.** An inset grouped cell masks its rounded corners, which cut off the first glyph of a header's last line.
72. **Questions (confirmations and how many you bought) are alerts.** On iOS 26 a confirmation dialog is a popover pointing at the view it is attached to; the tick that asks lives in a UIKit cell, so the arrow pointed at another row.
73. **Me Too and the verb are flat capsules with a 44 pt hit area; I'll Buy is accent on an accent tint.** Small bordered buttons drew heavy grey pills with 28 pt targets. I'll Buy is the row's next step, so it stands apart from the grey Me Too and Decide.
74. **Status lines wrap to two lines.** At one line, "Ren and Sora are both buying" lost its verb in English at 402 pt, and the status is the line people read.
75. **A circle being combined shows no verb.** Nothing there can change until the combine finishes (§3.6), so a verb could only fail.
76. **Your tick follows your own errand.** When you buy part of an item, the tick fills once your copies are bought; without this, a tick you had just tapped stayed empty while others still had copies to buy, and a second tap asked to take theirs over.
77. **The Item sheet does not list I Want This Too when the bottom capsule is I Want This Too.** The same action twice on one screen read as two different actions.
78. **Japanese buying statuses end in 予定 (「Renが買う予定」, 「自分が買う予定」).** 「自分が買う」 is the button; a status with the same words read as a second button.
79. **With no stored choice, the tab opens the active plan for the open catalog's Comiket changed most recently, then the most recent of any Comiket; a stored plan for another Comiket stays open.** A list asking which plan to open put a step before every plan on a new device; §5.1 has no such state. A plan you just joined for another Comiket must not disappear when the tab reconciles (Decision 54).
80. **Until Add to Plan is built, circle detail pushes the plan's Circle screen.** The old editor it pushed is deleted, and the Circle screen is the one place that shows a circle's items with every action and its notes.
81. **The Decide verb opens the Item sheet, and Who Owes Whom waits for its own screen (§5.7, §5.18).** Each is a screen of its own; the Plan screen's rows and verbs do not depend on them.
82. **The Plan screen has no inbox bell.** Notifications belong to Profile (§5.2.2, `profile-v2.md`), which carries the inbox entry. Until Profile shows the inbox, the inbox screen has no entry point; invitation links still open the invitation sheet.
83. **summer-run's first friend step adds アクキー at smycke, the first circle of Day 1.** The scroll-anchoring UI test (§7.3) needs a new row above what you are reading.
84. **Notes are saved through the store's memo drafts.** Each edit is kept on the device as a draft and committed with the §9.8 merge after 5 s idle, when the field loses focus, when you leave and when the app goes to the background. The drafts already survive a relaunch and carry the base text the merge needs.
85. **Adding circles writes one presence operation per circle in one batch, and a circle with its first want is one batch too.** One flush per circle made Add 3 Circles three round trips; the store's batch check refused a want on a circle the same batch adds, so it now allows writes to circles added earlier in the batch.
86. **A new invite link lasts until the end of the day after the plan's last event day (JST), at most 90 days; 7 days when the dates are unknown or past.** People keep forwarding links during the event and stop needing them after it; a fixed week either expired mid-event or outlived it.
87. **People and Settings reuses your link while it has at least 24 hours left and is not revoked.** A link about to expire would fail for the friend who opens it tomorrow; making a new link each visit would leave dozens of live links.
88. **Changing Link Works Until makes the new link first, then stops the old one.** Stopping first would leave you with no link when the new one cannot be made offline.
89. **The spreadsheet export is one CSV, replacing the ZIP export.** A CSV opens in Numbers, Excel or Google Sheets straight from the share sheet; the ZIP wrapped a CSV with circle cut images, so it had to be unpacked first, and the cuts are already in the app.
90. **Spreadsheet headers are Japanese only when the app is in Japanese.** The columns are read by people, and Korean or Chinese headers would not open more files than English ones.
91. **The Person page reads from your side.** Its rows carry your tick and verbs, so statuses written from the other person's side would describe actions you cannot take.
92. **People and Settings has no leading glyphs in the People section.** With glyphs, "Link Works Until" and its value broke onto two lines at 402 pt; without them the rows line up with the member faces.
93. **Plan changes the server refused are listed in People and Settings.** They are the plan's own data (a rename, an archive, a membership change); a list there is where the owner looks for them, and Discard and Try Again need a place.
94. **The Plan Tools footer says nothing while the plan is in sync and "Shows the plan as of" with the moment it stopped.** The time a plan became synchronized says nothing about how fresh it is an hour later, and the store keeps no sync time across launches. "Up to date" / 「最新の状態です」 under Archive Plan… read as a word about the archive (owner feedback 2026-12-18), and a plan in sync needs no line.
95. **The Invite notice follows the member list as it is.** A new plan's member list arrives after the plan opens, so a row decided on appear would never show on the plan that needs it most; the row only ever goes away while you look, when someone joins.
96. **The Join sheet names no inviter and no member count.** The invitation preview returns only the plan's name, Comiket and expiry; faces and a count would need the server change in §10, and an invented line would be wrong.
97. **Join dismisses as soon as the request is saved, and the tab opens the plan when it arrives.** Acceptance goes through the outbox, so it survives a lost connection; waiting in the sheet for the server would keep a spinner up for something that is already certain to happen.
98. **An already-joined plan is detected from the preview, not before it.** Only the preview says which plan a token belongs to; the sheet closes and opens that plan instead of offering Join again.
99. **Join with an Invite Link and the link sheet are one view.** Pasting moves straight to the plan in the same sheet; a second sheet for the plan would first have to wait for the paste sheet to finish dismissing.
100. **The root waits for other presentations by checking the key window every 250 ms.** SwiftUI has no signal for "nothing is presented anywhere", and a sheet requested while another is on screen or dismissing is dropped without an error.
101. **Requests from outside the tab go through `SharedPlanRouter`.** Joining and Open in Plan come from the root and from circle detail, which do not own the tab's navigation; the router switches tabs, and the tab carries out the request once the plan is in its list.
102. **Add to Plan searches an in-memory index of the open catalog.** The catalog is local and about 30,000 circles; one pass over normalized strings answers within a keystroke, needs no new database index, and reuses the map's space-code parser and the search normalizer, so "A04a" and kana-insensitive names behave as they do elsewhere.
103. **`plus` focuses search only when there are no favorites to add.** Favorites are the quickest source of circles, and the keyboard would cover them; Search Circles always focuses search, because that is what it says.
104. **Favorites in Add to Plan are your map favorites (bookmarks with a favorite colour) for the plan's Comiket.** They are on the device and include Circle.ms favorites once imported, so the list needs no network.
105. **A circle on both sides of a table is one search result, under its a side.** The catalog stores one record per side; Explore already pairs them, and two identical rows would read as a duplicate.
106. **Import Circle.ms Favorites replaces the Add to Plan sheet with the existing import screen.** That screen adds what it finds to the plan itself, so there is nothing to return to; one sheet at a time also avoids a sheet presented over a sheet.
107. **After one circle, Add an Item asks its question in the content, not the bar.** "What do you want at …?" names the circle and would be cut off between Not Now and Add; as a heading it wraps.
108. **On circle detail, In Plan describes the tab's current plan; every plan with the circle gets its own section.** The control answers "is this in the plan I am working on", which is what Add to Plan adds to; a second plan that also has the circle is still visible, as a section, without the control having to name several plans.
109. **Add to Plan with no plan for the Comiket opens New Plan first.** A friend planning a circle should not be sent to another tab to make a plan and then find the circle again; the item they came to add follows in the plan they just made.
110. **A section's plan syncs while circle detail is open, and the plan picked in Add an Item syncs while that sheet is open.** Rows show friends' changes as they happen, and an item can be recorded only on a connected plan (§9.5); a plan without the circle has no section, so the sheet holds its own sync.
111. **The removal confirmation is anchored to the In Plan control.** On iOS 26 a confirmation dialog points at its source; attached to the whole page it pointed at the cover image, far from the tap.
112. **Circle Page hides the plan control as well as the sections.** Inside a plan, In Plan's "Open in Summer run" would push the plan on top of itself; the plan's own Circle screen already has Add an Item and Remove from Plan.
113. **A `signed-out` Debug scenario exists.** Signing out inside a scenario reaches the refusing service client and fails, so the signed-out states (Plan with Friends) needed a scenario whose profile service answers "not logged in".
114. **The invite share sheet carries its own preview.** Without one, iOS fetches the link's web page for a title before anyone has opened it, which costs a request and can show the page's error text instead of the plan's name.
115. **Activity leaves out your own changes.** The server never sends an event to the person who made it (`plan-notifications.ts`), and Activity reads only the inbox; adding your own from the local ledger would mix two sources with different read states, for changes you already know about.
116. **An Activity line opens one place.** A group that touches one item opens its Item sheet even when it spans several wants of that item, one that spans items opens the circle, and an open question opens the Decide sheet, so every line lands where its words point.
117. **The latest-activity row skips questions.** The decide notice above it already counts them; showing "Needs a decision" there said the same thing twice.
118. **Export a Copy shares the recovery document as a JSON file.** The ZIP export is gone (Decision 89), and the recovery document is exactly what support needs to restore the changes; the share sheet can save it to Files or send it.
119. **A `summer-run-unsent` Debug scenario exists.** Its server refuses the first sync frame as an invalid change, so the notice, the Unsent Changes screen and a Try Again that succeeds can all be seen without a broken server.
120. **A Paid mark remembers the amount it was made for.** A debt that grows after you marked it paid reads as unpaid again, instead of hiding the new money behind an old tick.
121. **Copies no claim explains belong to the one person who recorded them, or else to the one person who left holding a claim; otherwise the want is unclear and left out of Who Owes Whom.** Guessing between two candidates would put money on the wrong person; the footer says what was left out.
122. **A list resting at the top stays at the top when a row arrives above it.** Scroll anchoring keeps your place once you have scrolled; at the top it pushed a new notice under the lens bar, unseen.
123. **A tapped notification opens through the inbox.** The push carries only the plan and event IDs, so the client finds the event in the inbox and opens what its Activity line would; the push and the inbox never disagree about where an event leads.
124. **The tab bar accessory is used only from iOS 26.1, through `tabViewBottomAccessory(isEnabled:)`.** On 26.0 the accessory cannot be detached without rebuilding the `TabView`, which would reset every tab; those systems use the Plan screen's bar, as iOS 18 does.
125. **On the Circle screen of the only circle left, the accessory reads "Last stop today".** "Next: smycke" on smycke's own screen read as a mistake; at the last circle of a longer order it points back to the first still to visit, which is where the Later circles wait.
126. **With nothing bought and nothing to buy today, the accessory reads "Nothing to buy today".** "Nothing left to buy today · 0 bought" implied a list that was finished.
127. **Later is stored per person, plan and day on this device.** It is a walking order, not a plan change; nobody else needs it, and a new day starts from the walking route.
128. **The Map and the accessory follow the plan the tab shows (§4.3), not only a stored choice.** On a new device, or before the tab was opened, they showed nothing while the tab would open a plan.
129. **Map state glyphs are drawn in the space and scale with the map.** A fixed-size badge would cover neighbouring spaces when zoomed out; at walking zoom the glyph is legible, and zoomed out the green fill still marks the plan circle.
130. **The Map's plan card puts Open in Plan under its text.** Beside the text, the button left 170 pt for "2 items wanted here · You're buying 1", which broke at the separator; when both circles of a space are in the plan, each card names its circle.
131. **The readable width is 680 pt from the section insets, not the readable content guide.** The guide changes with Dynamic Type and is narrower than the cards drawn elsewhere at 680 pt; one number keeps the list and the Decide sheet aligned.
132. **Sheets open at `.large` in iPhone landscape and as form sheets on iPad.** A medium detent in landscape leaves a strip too short for the content; on iPad, detents do not apply to form sheets.

133. **The plan subtitle shows why editing is off before "Offline".** A device that never connected is refused, not out of signal, and "Offline" sent people looking for a network problem.
134. **The lens chips grow with their text.** A fixed 34 pt capsule clipped the count at larger sizes; 7 pt vertical padding over a 34 pt minimum keeps the default look.
135. **One capsule slides behind the chips instead of a `matchedGeometryEffect` per chip.** Each chip owning a copy of the highlight made two capsules cross-fade mid-switch; one capsule at the selected chip's anchor slides and nothing else moves.
136. **A lens change swaps the list without animation.** The diffable update animated rows sliding between lenses, which read as the list scrolling; only the highlight moves.
137. **The chips' glass turns to `.identity` when selected rather than being removed.** An `if` around the modifier changed the view's identity, and the label vanished for a frame on every switch.
138. **At accessibility sizes the circle row stacks the name over the pill and count.** Beside a wrapped name the count and pill had about 60 pt and broke one character per line.
139. **An off control still takes its tap and says why.** A disabled button let the tap fall through to the cell, which opened the Item sheet; the reason as a toast answers the question the tap asks.
140. **"just now" is spoken, not shown.** Appending it to the status line changed the line's width for ten seconds after every friend's change and could push it to a second line.
141. **The Item sheet's short detent is 0.64 of the screen.** At `.medium` the bottom capsule covered the last want; 0.64 shows the summary and three wants above it on a 402 pt phone.
142. **The Item sheet does not repeat "already bought" under your stepper.** The want's own subtitle says "Bought by Aoi", and Remove My Want is simply absent while something is bought for you.
143. **The Circle screen footer is worded from your side.** Its sum counts only your purchases, so "Nothing bought here yet" was false when a friend had bought here.
144. **Combining has a sentence of its own.** It appears only when you tap a dimmed control or open the item sheet; it says that the wait is short and that trying again works.
145. **Japanese dates put the weekday in full-width brackets after the date.** 「8月11日（日）」 is how event pages and catalogs write it; 「日, 8月11日」 copied the English order.
146. **Hall headers keep the app's hall names.** "West Halls" and "East 1–3" follow the catalog's map grouping, the same names the Map tab uses, so a person never sees two names for one hall.
147. **The selected lens is stored under a key namespaced by the server environment, and a scenario launch clears it.** Plan IDs repeat across Debug scenarios and environments, so a lens chosen in one leaked into another.
148. **The Decide sentence says when as one phrase.** Today it is "at 11:05"; another day it is "on Aug 10 at 22:58", where a date and time in one slot read "at Aug 10 at 22:58".
149. **"For you" sits under the time in Activity.** Inline after the sentence it split the sentence and left "×2" on a line of its own.
150. **The tick asks one alert, with the count in the confirmation.** Bought by Me opened the count alert from inside the closing confirmation, and the closing alert took the new one with it, so ticking an item a friend was buying for 2 or more copies recorded nothing. One alert per tap also saves a step, and an answer clears only its own prompt.
151. **Above 4 copies the count alert has its own number field.** "Other…" opened a second alert, the same failure as above.
152. **The buying status names only the people still buying.** "3 people are buying · 3 of 4 bought" counted two people who were done; "Sora is buying · 3 of 4 bought" says who is still out shopping. "Both" and "all 3" apply only while nothing is bought, because afterwards the one named is buying what is left.
153. **A row button moves under its text above the default size instead of wrapping.** At xxxLarge in Japanese the capsules broke into 「自分が/買う」 beside a two-line status, two ragged blocks side by side. At the default size the two-line status stays, which keeps the 124 pt row.
154. **The Item sheet's bar is empty when there is no next step.** Repeating the summary's status there added nothing, and the rows under it read through the glass.
155. **Add Circles is disabled in the toolbar, not hidden, when editing is off.** Hiding it moved the title between states. A toolbar button ignores a dimmed style of its own, so it cannot stay tappable to explain itself as row controls do; the subtitle beside it gives the reason.
156. **The circle row counts what the lens shows.** In Needs a Buyer, "2" over one row read as a missing item, and the day header already counts the lens.
157. **The latest-activity row puts the circle on its own line.** Appended to the sentence, a long Japanese circle name broke across the line.
158. **English totals of Who Owes Whom drop "in all".** "You're owed ¥500 in all" wrapped in the notice row. The catalog keys keep "in all" only to stay apart from "You owe Ren", whose Japanese differs.
159. **A combining row shows no combining state.** "Combining…" and its merge glyph named an internal step that nobody could act on (owner feedback 2026-12-18). The row keeps its status and dims its controls.
160. **The wanters line has no member-colour tints.** A row of tinted capsules in up to six colours read as noise; the colour stays in the monogram faces.
161. **Keeping a value two people both recorded writes it again.** Ticking the same copy on two phones is the commonest disagreement on the day. Automerge's `getAll` returns a set, so the two equal writes looked like one and the answer "1 bought" was dropped as a no-op while the question stayed open; the ledger, which the Decide sheet reads, still had both. The server already treats an equal write over a register conflict as a real write.
162. **A Decide answer that writes nothing is a failure, not an answer.** Moving on after a no-op told the person the question was settled when it was not.
163. **The after-event notice joins the first notice decision when the catalog's days arrive.** The days load just after the Plan screen appears; deciding without them left Who Owes Whom out until the next visit, and adding it later inserted a row above what you read.
164. **At accessibility sizes the wanters' names wrap under the faces.** Beside the faces, the names had the narrow column that was left.
165. **A circle row stacks when its space line would not fit, at any size.** At xxxLarge the Sold out pill and the count cut "West あ02a · Wall" to "West あ02a ·…"; the space is what people walk to.
166. **A bought count and an item's copies stay on one line.** "2 of" / "4 bought" and "新刊" / "×2" split across lines; no-break spaces keep each a unit while the sentence still wraps after its separator. A Japanese name may break between any two characters, so a short item name also carries word joiners; at xxxLarge "Hina will buy 新" / "刊 ×2" became "Hina will buy" / "新刊 ×2". Names over 12 characters wrap as usual so they never overflow.
167. **The Undo toast reads "Marked 新刊セット bought".** It matches "Marked 新刊セット sold out" and "Marked 新刊セット available" beside it.
168. **Rename… has the pencil icon and asks for the name in an alert.** The system `RenameButton` is the only control that starts editing the title in place, and in a title menu the system draws it with no icon (a plain button reading the environment's rename action does nothing there, and `.labelStyle(.titleAndIcon)` adds no icon). The owner asked why Rename has no icon (feedback 2026-12-18); an icon like every other item outweighs editing in place, so the title is no longer a binding.
169. **A claim that names you needs no member list, and the last complete member list is kept on the device.** Buyer checks needed a list fetched in the same launch, so after iOS ended the app at a circle with no signal every tick and I'll Buy failed with a permission error. The server validates every buyer anyway, so a stale list risks only a refused claim for someone who left meanwhile.
170. **A notice row whose cause clears while you look stays and says so.** Dropping it moved every row below by 44 pt or more exactly when a friend answered the last question or the first sync turned editing on.
171. **A confirmation that names two or more buyers has its own plural sentence.** A list of names with a singular verb read "Aoi and Sora is buying this"; Japanese, Korean and Chinese keep one sentence.
172. **The Your wants row is one catalog string, "Your wants · 1 of 3 bought".** Joining a bare number left "3" without a unit in every language.
173. **A primary capsule that is off draws a grey fill and a grey label, tested at 4.5:1.** The lime fill's forced near-black label vanished on the system's dark disabled glass and made the light one look tappable.
174. **The Item sheet's status keeps two lines' room under the price line.** A status that grew after I'll Buy pushed every want down while you tapped; with the room last, the spare line reads as the gap before Who Wants It.
175. **The loading tab root draws the Plan screen's chrome.** The lens bar attaching when the plan arrived pushed the list down about 50 pt.
176. **Add to Plan keeps its bar while searching.** Focused search hid the title, so nothing said which plan the circles went to.
177. **Until the Event Ends is offered only before the event is over.** Afterwards it meant a week, the same as 1 Week.
178. **A want whose bought count is undecided is left out of Who Owes Whom.** Crediting the one claimant answered the open question silently in money; the person who handed the copy over may be the other one.
179. **The board waits while the first sync is on its way, for the member list and the edit permission.** Without them friends read "Someone", your own wants "(You left)", and the notices were decided from that, so "Connect once to start editing" stood a second before editing turned on. Offline the board shows without it, because a skeleton that never ends is worse than missing names.
180. **The unsent notice follows the store even without a board.** Try Again starts a fresh sync session whose board waits for the member list; deciding notices only with a board left "Some changes weren't sent" on the plan, opening a screen that warned about changes already sent.
181. **Unsent Changes says when everything was sent.** Reached in the moment Try Again finishes, it otherwise showed the refusal text with no actions, telling the person their data was at risk.
182. **The More menu's disabled Remove for Everyone carries its reason as the row's subtitle.** A menu row drops a second Text inside a Label's title; as direct Texts of the button's label the reason shows (dx §1.2 rule 3: a row that is off says why).
183. **A read-only Item sheet shows your quantity as text, not as a disabled stepper.** The system stepper kept its + at full strength when disabled, so it looked live while taps did nothing (dx §1.2 rule 3: a row that is off never looks live); the reason already sits above the bottom capsule.
184. **A bought want shows a small filled tick on its face.** A trailing tick widened the line, so ticking an item folded a named wanter into "+1" under the finger; a badge on the face costs no width and matches the row's own tick. Earlier faces sit on top, so the badge is never under the next face.
185. **The Undo toast's place takes taps for 650 ms after it goes.** A tap aimed at Undo just as the toast expired landed on Me Too underneath and added a want.
186. **Decide's Undo toasts name the item.** Decide answers several questions in a row; "Ren buys it" did not say which.
187. **The ten minutes before Combine Lists count from the first time this device saw the conflict in sync, kept across launches.** Held only in memory, a relaunch restarted them, so with the designated device away the decision might never appear. A copy not yet in sync adds no decision, because the conflict may have been settled elsewhere.
188. **The Decide sheet has its own action center and hands its toast to the presenting screen when it closes.** On the presenting screen's center, a toast for an answer that moved on to the next question was drawn under the sheet and replaced by the next answer's toast before anyone saw it. Handing the toast over on close keeps the last answer's Undo visible on the screen underneath, for the rest of its 5 s.
189. **The undo manager's handler holds the action center that registered it.** The undo manager keeps its target unowned. A sheet's center went away with the sheet, so shake-to-undo or ⌘Z after closing the sheet called into freed memory and crashed.
190. **Count Both has no Undo.** Its Undo wrote back the board's winning value, which closed the question as one side's count and dropped the other person's purchase from the plan and from Who Owes Whom. An Undo that brought the question back would need two values written at once again, which one device cannot do (decision 62), and holding the write back for 5 s would leave the question open for everyone and lose the answer if the app ended. So Count Both records the choice like picking one of the counts.
191. **A toast offered after the Decide sheet closed goes to the screen underneath.** The hand-off ran before a slow write's toast existed, which then showed on the sheet's center after the sheet was gone, with its Undo unreachable.
192. **At accessibility sizes the Undo toast stacks Undo under the message.** Beside the button the message got a line and a half and lost the item's name, and Undo broke inside its word (「取り消 / す」).
193. **The Plan board waits for the catalog's first lookup.** The board's first frame had no day or hall headings, no circle names and no notices, and every row moved down a moment later. The lookup reads the device, so the wait is short; a skeleton is still while a moving list is not.
194. **The Circle screen's header opens the circle page.** The page was only in the More menu in the top corner, where the owner, testing on an iPhone, could not find it. The header is the circle's name, cut and space, the first thing people tap when they want "this circle"; as a card row with a chevron it reads as a link the way Settings' account row does, and nothing else on the screen needs the gesture. The More menu no longer repeats it.
195. **The sold-out line is its own row under the header.** Its Available Again button inside the header's tap would make one touch mean two things.
196. **The circle row's context menu offers Circle Page and Show on Map.** A tap on the row keeps opening the Circle screen, where the plan's items and ticks are, because that is what a plan's row is for; the menu reaches the catalog page and the map in one step without leaving the plan's order.
197. **At accessibility sizes the sold-out row stacks Available Again under the line and drops its glyph.** Three columns squeezed the line and the button so that both broke inside words ("Avail- / able", 「取り消 / す」) and the glyph outgrew its column. With the glyph kept, the indented button had too little room for 「完売を取り消す」 at the largest size; the header already drops its cut at these sizes, and the line says what the glyph showed. Without the cut, the header's text moves from the cut's 12 pt to the 16 pt text inset where the sold-out row, the item card's ticks and the notes start, so the header and the stacked row start at one left edge instead of two edges 4 pt apart.
198. **The Circle screen header's VoiceOver button is its whole cell, with no hint.** Focus outlines the card the user sees, chevron included, rather than only the text inside it; the label ends in "Circle Page" and the button trait says it opens, so a hint repeated both.
199. **The item sheet has no way to the circle page.** The sheet is about one item and opens over the Circle screen, whose header is that way; a third entry would add a menu item for a page one swipe away.
200. **A row names what there is to decide.** "Needs a decision" / 「決めることあり」 did not say what was wrong (owner feedback 2026-12-18). Each kind of question has a short status; the activity feed keeps "Needs a decision:" as a label before its own text.
201. **Me Too is a quiet text button.** A grey pill on every row competed with I'll Buy and Decide, the one step that matters (owner feedback 2026-12-18).
202. **The clock waits 5 seconds online.** A glyph that appeared for every tap and vanished a moment later was an internal state that nobody could read (owner feedback 2026-12-18). Offline, the clock shows at once, because the change will not reach the plan soon.
203. **Sold Out is a grey capsule beside the next step, and marking asks once.** As a section at the bottom of the list it was out of sight, and a swipe marked an item sold out with no word, which stops friends from buying it (owner feedback 2026-12-18). The question costs one tap; Undo stays for the rest.
204. **Invite People is its own page.** The link, its expiry and the stop buttons sat above the people in People and Settings, and the title menu had Invite People… and People and Settings opening the same screen (owner feedback 2026-12-18). People and Settings now lists people, then one row to Invite People.
205. **Add to Plan is lime; Favorite is never lime.** Both buttons looked the same, and Favorited took the lime fill, so the plan action did not stand out on the page where friends add circles (owner feedback 2026-12-18).
206. **No text names an internal state.** 未送信, 送信待ち, 最終同期, 競合 and 決めることあり told a first-time attendee nothing (owner feedback 2026-12-18, #109 W7.4). Changes that did not reach friends say so (「メンバーに届いていません」, 「共有できなかった変更」); the Plan Tools footer says which moment the plan shows; an open question says 「選んでください」, and a row whose question has no name says that friends' changes differ.
