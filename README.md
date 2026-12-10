<p align="center">
  <img src="docs/readme/eidis-icon.png" width="120" alt="EIDIS app icon" />
</p>

<h1 align="center">EIDIS</h1>

<p align="center"><b>Every Idea, Documented, Indexed, Structured.</b></p>

<p align="center">
EIDIS is the AI that runs the DECHIVE archive. It lives on a Mac, reports to an iPhone,<br />
and does the daily work of collecting, drafting and filing, so that the human in the loop only has to decide.
</p>

<p align="center">
  <img src="docs/readme/d-checks-e.png" width="360" alt="D, the human, catches a mistake made by E, the AI" />
</p>

<p align="center"><i>AI creates answers. Humans verify them.</i></p>

---

## Who does what

<table>
  <tr>
    <td width="50%" valign="top" align="center">
      <img src="docs/readme/dechive-d.png" width="140" alt="D, DECHIVE" /><br />
      <b>DECHIVE</b> · the human
    </td>
    <td width="50%" valign="top" align="center">
      <img src="docs/readme/eidis-e.png" width="140" alt="E, EIDIS" /><br />
      <b>EIDIS</b> · the AI
    </td>
  </tr>
  <tr>
    <td valign="top">
      <ul>
        <li>Sets the rules every job follows, and rewrites them when a result is wrong</li>
        <li>Reads each draft to the end on the iPhone, then approves it or holds it</li>
        <li>Judges the results, not the steps</li>
        <li>Keeps the final say on anything that can't be undone: deleting, money, sending mail, posting to social media</li>
      </ul>
    </td>
    <td valign="top">
      <ul>
        <li>Collects from the sources, twice a day</li>
        <li>Sorts what it found, drafts the pieces, and checks its own work before asking</li>
        <li>Publishes only what DECHIVE approved</li>
        <li>Notices when something changes or breaks, and says so without being asked</li>
      </ul>
    </td>
  </tr>
</table>

---

## How a day runs

```mermaid
flowchart TD
    T([00:00 / 12:00]) --> C[Collect]
    C --> S[Sort and review]
    S --> D
    subgraph D [The day line]
        direction LR
        A[AI Update] --> K[Knowledge] --> L[LETTER] --> WD[Wiki draft] --> WV[Wiki check]
    end
    D --> P{{iPhone approval}}
    P -->|approve| PUB([Publish])
    P -->|hold| H([Kept, not published])
    D -. any failure .-> E[[Error box]]
    E -. fixed .-> D
```

1. **Collect.** At 00:00 and 12:00 EIDIS reads its source list, drops pages that are not real news (no date, index pages, site roots), and keeps the rest.
2. **Sort.** One pass sorts each item into a lane: AI Update, blog material, impact on our own work, or excluded. A separate pass reviews that sorting before anything moves on.
3. **Draft.** The day runs as one line, each step waiting for the one before it:
   AI Update → Knowledge → DECHIVE LETTER → wiki draft → wiki check.
4. **Approve.** Every draft lands in the approval tab on the iPhone: Knowledge, AI Update, Wiki and Letter. It has to be read to the end before it can be approved. A hold keeps it out of public view.
5. **Publish.** Approved work goes live on [dechive.dev](https://dechive.dev), [dechive.wiki](https://dechive.wiki) and [letter.dechive.app](https://letter.dechive.app). For the LETTER, the public site build has to pass before anything is pushed.

The iPhone shows the same line as a live workflow: which step is running, which ones finished, and which went to the error box.

---

## When something breaks

Every automated job reports its failures to one place, the **error box**, and every failure climbs the same ladder:

1. **Try again.** Temporary errors are retried after 10 min, 30 min, 1 h, 3 h and 6 h.
2. **Fix and try again.** For content errors EIDIS changes only what the error points at, checks the result locally, and reverts if the check fails. At most once a day.
3. **Hand it over.** If it still fails, EIDIS says so out loud and it appears on the iPhone under "needs a look".

The ladder never publishes, deletes or posts anything. After 08:00 EIDIS gives one summary of the night's errors.

---

## What EIDIS never does

- Publish a draft that was not approved
- Delete published work
- Place a stock order. The stock board is read-only: it follows the daily S&P 500 savings, the top movers, and the news behind them.
- Post to Instagram or Threads. Those are run by hand.
- Send a LETTER issue by email on its own

---

## Also on the Mac

- **YouTube desk.** Collects channel numbers every day and runs title experiments. Each change is kept or reverted after 7 days, judged against how the videos that were not changed moved over the same period.
- **Speaks first.** Any worker that finishes or fails posts a notice, and EIDIS says it out loud. Before 08:00 notices are held and given once in the morning.
- **Voice.** Wake word, local text-to-speech, and conversation in Korean or English.

---

## Repository

| Path | What's inside |
| --- | --- |
| `macos/` | The Mac app (SwiftUI): the day line, approvals bridge, error box, studio, boards |
| `ios/` | The iPhone app: approval tab, live workflow, alarms, chat |
| `jarvis/` | Python services: local server, error box, notices, repair, YouTube workers |
| `tools/` | Collector, AI Update and Knowledge desks, wiki tools, voice and wake word |
| `tests/` | Automated checks for the Python side and source contracts |
| `docs/` | Plans and design notes |

> The code still uses the project's earlier name, JARVIS, in many file and type names.

### Build and test

```bash
# Mac app
swift build --package-path macos -c debug
bash macos/scripts/package-app.sh
bash macos/scripts/install-app.sh

# Tests
python3 -m unittest discover -s tests -p 'test_*.py'
```

---

<sub>A personal system, built and run by one person. Mac build 477 · December 2026.</sub>
