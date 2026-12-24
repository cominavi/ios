# Comiket toolbox sources

Research checked on 2026-08-09 for the C108 attendee toolbox. Operational
details can change; the app links to the live source instead of treating this
snapshot as authoritative.

## Core attendee needs

| Need | Extracted feature | Primary source |
| --- | --- | --- |
| Live changes | Put the committee's official X and website first. | [Comiket official site](https://www.comiket.co.jp/), [@comiketofficial](https://x.com/comiketofficial) |
| Admission | Keep ticket/wristband and applicable original photo ID in the checklist. Link the current entry schedule instead of copying it into app logic. | [C108 admission](https://www.comiket.co.jp/info-a/C108/C108EntryTicket2.html) |
| Rules | Link the full catalog notes and distill only high-value reminders: no overnight queuing, no unconsented photography, and follow staff instructions. | [C108 catalog notes](https://www.comiket.co.jp/info-a/C108/C108CtlgNotes.pdf), [official beginner day-of guide](https://harenohi.comiket.co.jp/index.php/beginnersguide/generals/attention/) |
| Circle planning | Make the Web Catalog and official downloadable circle maps easy to reach; remind people to save priorities offline because the event cannot be covered exhaustively in one day. | [official beginner research guide](https://harenohi.comiket.co.jp/index.php/beginnersguide/generals/guidepre/), [C108 circle maps](https://www.comiket.co.jp/info-a/C108/C108CtlgMap.html) |
| Packing | Offer a persistent checklist: admission, applicable ID, phone/battery, water/electrolytes, heat protection, medicine, charged IC card, small cash, offline plan, bags, and weather gear. | [official packing guide](https://harenohi.comiket.co.jp/index.php/beginnersguide/generals/guidelist-s/) |
| Heat | Surface hydration, rest, and cooling. C108 specifically has no convenience store in the East area, so participants should obtain drinks before entering it. | [official C108 heatstroke guidance](https://www.comiket.co.jp/info-a/Heatstroke.html), [C108 food information](https://www.comiket.co.jp/info-a/C108/C108Food.html) |
| Venue facilities | Link building floor maps, lockers, accessibility, OpenRoaming Wi-Fi, first-aid/AED information, and lost property. The first-aid rooms do not provide medicine or resident clinicians. | [Big Sight services](https://www.bigsight.jp/visitor/services/), [Big Sight FAQ](https://www.bigsight.jp/organizer/faq/), [Comiket lost and found](https://www.comiket.co.jp/info-a/LostsAndFounds.html) |
| Cosplay | Link current changing-room, cosplay-area, prop, costume, and photography rules plus the cosplay-specific official X account. | [Comiket cosplay support](https://www.comiket.co.jp/info-p/), [@comiket_cosplay](https://x.com/comiket_cosplay) |
| Travel | Direct users to Tokyo Big Sight with current transit directions, then defer to official operator schedules. Do not draw or promise an internal event route. | [Big Sight access](https://www.bigsight.jp/visitor/access/), [Rinkai Line](https://www.twr.co.jp/route/tabid/102/Default.aspx), [Tokyo BRT C108 service](https://tokyo-brt.co.jp/caution/547) |
| Weather | Link live public-agency sources rather than cache a forecast in the catalog. | [JMA Tokyo forecast](https://www.data.jma.go.jp/multi/yoho/yoho_detail.html?code=130010&lang=jp), [Ministry of the Environment WBGT](https://www.wbgt.env.go.jp/sp/wbgt_data.php?region=03&tab=td) |
| International visitors | Provide the official English C108 guide, international X, and official Simplified Chinese beginner material. | [C108 international guide](https://www.comiket.co.jp/info-a/TAFO/C108TAFO/index.html), [@comiket_intl](https://x.com/comiket_intl) |

## C108 notices represented in the app

- C108 runs on 2026-08-15 and 2026-08-16 at Tokyo Big Sight.
- East Halls 4–6 are unavailable during renovation.
- The East area has no operating convenience store for C108; obtain drinks
  before entering or use vending/catering options.
- Every general attendee needs an admission ticket or wristband; only PM entry
  wristbands are offered on site.
- Crowds, queues, entrances, and access instructions can change. The toolbox
  tells attendees to follow current signs and staff instead of presenting a
  static indoor route.

## C109 edition (checked 2026-12-24)

C109 runs on 2026-12-29, 30 and 31. The app carries one edition per Comiket
(`ComiketToolboxEdition`); the newest one that has not ended applies.

| Fact in the app | Source |
| --- | --- |
| Reception for Early Entry 08:00–10:00, each person at the reception time printed on the ticket and not before it; changing room reception slot A 08:00–09:30, slot B 09:30–11:00; ID: the original of a passport or of a photo ID from a Japanese public authority | [C109 ticket types](https://www.comiket.co.jp/info-a/C109/C109EntryTicket3.html), [C109 tickets in English](https://www.comiket.co.jp/info-a/TAFO/C109TAFO/ticket.html) |
| Reception for Early Entry opens 08:00; Early Entry 10:30; changing-room early entry 11:00; AM Entry 11:00; PM Entry about 12:30; circle spaces close 16:00 | [C109 admission](https://www.comiket.co.jp/info-a/C109/C109EntryTicket2.html) (page of 2026-12-17) |
| Corporate booths 10:30–17:00 on Days 1 and 2, until 16:00 on Day 3; cosplay areas end 16:00 on the last day | [C109 overview](https://www.comiket.co.jp/info-a/C109/C109Info.html) |
| PM Entry from the West and South side only; on-site PM wristbands; everyone enters from West and South after 12:00 (catalog notes, p. 19); the QR Ticket Exchange next to the Rinkai Line station 08:00–12:30, then at the Entrance Plaza | C109 admission page, [C109 tickets in English](https://www.comiket.co.jp/info-a/TAFO/C109TAFO/ticket.html) |
| East Halls 4–6 closed; halls in use | [C109 catalog notes](https://www.comiket.co.jp/info-a/C109/C109CtlgNotes.pdf), [C109 circle maps](https://www.comiket.co.jp/info-a/C109/C109CtlgMap.html) |
| No re-entry from the East side | C109 food information, [C109 cosplay page](https://www.comiket.co.jp/info-p/) (page of 2026-12-12) |
| No convenience store in the East area | [C109 food information](https://www.comiket.co.jp/info-a/C109/C109Food.html) (page of 2026-12-22) |

What can change without an app release:

- **Days and entry times.** `ComiketEntrySchedule` reads `days` and the
  tickets' `entryTime` from the event layer the app holds
  (`/api/v2/event-layers/109`, bundled snapshot as fallback). The Tickets and
  Entry page and the reminders follow them. `ComiketReminderRefresher`
  asks the service for the layer at launch and on each return to the
  foreground, and reschedules set reminders when a time moved. Reception and closing times are not in the layer;
  they change only with a release. Layer days more than a week before the
  bundled first day, or after the edition ends, are taken for a mistake and
  the bundled days stand.
- **Notices.** A layer with an optional top-level `notices` member replaces
  the bundled list:
  `[{"id": "...", "text": {"ja": "...", "en": "...", "ko": "...", "zh-Hans": "...", "zh-Hant": "..."}}]`.
  A missing language falls back to English, then Japanese. A member of the
  list that is not a notice is skipped. An empty list, like a missing
  member, leaves the bundled notices. App 1.0.1 ignores the member.

Reminder identifiers are `cominavi.event-reminder.c<N>.day<D>.<kind>`, and the
stored choices are keyed by Comiket, so a C108 choice never turns on a C109
reminder and no two identifiers collide. The app keeps pending reminders for
one Comiket at a time: setting the C109 reminders removes any pending request
with the `cominavi.event-reminder` prefix, as 1.0.1 did.

The checklist and the links follow the season: a December Comiket swaps the
heat item for cold protection and hides the heatstroke and WBGT links.

## Product boundaries

- Resource descriptions summarize why a link is useful, not its full contents.
- Checklist state is private to the device and is not uploaded.
- The venue action opens public-transit directions to Tokyo Big Sight only.
- ComiNavi does not claim that a particular internal walking path is available.
