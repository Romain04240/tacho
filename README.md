<div align="center">

# Tacho

**Your Mac was slow an hour ago. What was it doing?**
A flight recorder for macOS — it runs quietly, remembers, and answers afterwards.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-1d1d1f?logo=apple&logoColor=white)](#building-it)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](#building-it)
[![No network access](https://img.shields.io/badge/network-no%20permission%20requested-2ea44f)](#nothing-leaves-your-machine)
[![58 tests](https://img.shields.io/badge/tests-58-2ea44f)](Tests)
[![English · Français · Español](https://img.shields.io/badge/languages-EN%20%C2%B7%20FR%20%C2%B7%20ES-0a7cba)](#three-languages)
[![MIT licence](https://img.shields.io/badge/licence-MIT-0a7cba)](LICENSE)

### [⬇︎ Download the app](https://github.com/Romain04240/tacho/releases/latest)

Signed and notarised by Apple — macOS 14 or later.

</div>

**En français :** Tacho garde un historique local de l’activité de votre Mac pour comprendre un ralentissement même après sa disparition.

[← All projects / Tous les projets](https://github.com/Romain04240)

![Tacho showing the Mac activity timeline, load breakdown and busiest processes](Docs/images/window.png)

---

## Why "Tacho"

A **tachograph** is the paper disc lorries have carried since the 1950s. It
turns with the vehicle and records continuously — speed, driving time, stops.
Nobody watches it during the journey. It is read *afterwards*, to understand
what happened.

That is exactly what this app does for a Mac, and why its main view is a disc.

---

## The problem

Activity Monitor tells you what is happening **now**. That is almost never when
you need it.

The fan spins up while you are in a meeting. The machine crawls for ten minutes
and then recovers. Someone calls support and says *"my Mac is slow"* — and by
the time anyone looks, everything is fine. The evidence is gone, and the
conversation turns into guesswork.

Tacho records continuously so that the question can be answered later:

> **At 11:40 this morning the load hit 96 %, the chip reached 84 °C, and the
> process responsible was `swift-frontend`, with fourteen copies running at
> once.**

That is the whole point. Everything below serves it.

---

## What it looks like

**Left column — the machine at a glance.** The tachograph disc draws the whole
displayed range as a single object: one spoke per moment, its length the load.
Hover it to read a precise minute, click to isolate it. Underneath: what Tacho
concludes, the live reading, and the machine inventory a repairer asks for
first — model, system, uptime, battery health, Wi-Fi generation, Bluetooth
controller, display, startup items, recent crashes.

**Top right — the timeline.** Load over time, with the thermal state as a
background band. Drag sideways to isolate a period; the rest of the window
follows. Marked periods appear in green.

**Middle right — what makes up this load.** The same minutes, broken down by
process. Switch measurement — processor, memory, disk, network, energy — to see
who weighs on the one you care about.

**Bottom right — process by process.** Averages and peaks over the selected
period. Headers sort: one click ascending, two descending, three back to the
natural order. Percentages are relative to the **whole machine**, so they add up
to the curve above.

---

## The menu bar

Tacho lives in the menu bar. The icon is a small tachograph disc whose fill
follows the load, and the badge follows the thermal state macOS reports:

![The four states of the menu badge](Docs/images/menu-states.png)

* **Normal** — nothing to report. The menu says so rather than showing noise.
* **Fair** — macOS is starting to account for heat. Nothing is throttled yet.
* **Serious** — macOS is reducing performance to contain heat. *This is the
  moment the machine feels slow.*
* **Critical** — heavy throttling to protect the hardware.

The disc also **turns at the pace of the load** — faster when the machine works
harder. It is the one thing Tacho tells you continuously without opening
anything. The frame rate is capped at sixteen per second, lowered to five on
battery, and the animation stops when the machine sleeps or when the system asks
for reduced motion: an app that measures power draw has no business wasting it.
The load percentage can be shown next to the icon, and is off by default.

Under the badge, the processes that stand out right now, averaged over the last
readings rather than sampled from a single instant — a one-off spike is not a
culprit.

The menu then offers, in this order:

| Item | What it does |
|---|---|
| **Open the window** | The full retrospective view above. |
| **Export the last 24 h as a PDF…** | The report, without opening anything. |
| **Send by email…** | Prepares a message with the report attached. Tacho **never** sends it — the compose window opens and you decide. |
| **Settings…** | Startup, language, retention, sampling rate on battery, export options, power measurement. |
| **Quit Tacho** | Labelled *stops recording*, because that is what it means. |

Closing the window does not stop anything: collection continues. That is
deliberate — a black box that stops when you look away is not a black box.

---

## What each process actually is

A list of process names helps nobody. `WindowServer`, `mds_stores`,
`kernel_task` mean nothing to the person whose Mac is slow, and a support call
stalls right there.

Click any row and Tacho explains it: what it is, why it might be busy, who
launched it, who signed it, and what it did over the selected period.

![Two process explanations](Docs/images/menu-detail.png)

About fifty-five processes are described in plain language — browsers and their
helpers, Spotlight indexing, Time Machine, photo analysis, compilers, Docker,
video-conferencing. Anything unknown still gets its parent process, its code
signature, and its numbers.

Two details worth knowing:

* **Identical processes are totalled by name.** A build launches dozens of
  short-lived compiler processes; individually invisible, together they are the
  load. Tacho shows `swift-frontend ×14`.
* **Percentages are per machine, not per core.** Activity Monitor counts per
  core, which is why it shows 228 % where Tacho shows 22.8 %. Each panel says so,
  with the conversion.

---

## Marking what you see

The hardest support scenario is *"it was slow, but it is fine now"*.

Press **Mark**, describe what you are seeing in a few words, and close the
marking when it stops. Tacho keeps the whole period, in green on the timeline
and in the thirty-day history column. The exported report then **centres on that
period** instead of unrolling the entire day.

It is the one piece of information no measurement can produce: a human saying
*this is when it went wrong*.

---

## The report

A PDF that reads without Tacho installed, meant to be sent to whoever is going
to look at the machine.

1. **Cover** — the tachograph disc, the period as a single coloured band with
   marked periods in green, and what Tacho concludes, ranked by importance.
2. **Figures** — peak load, highest thermal state, peak chip temperature,
   coverage, marked and detected periods, the machine inventory.
3. **One section per marked period** — the load curve, the processes running,
   and a **full set of readings**: processor by core cluster, memory, swap, disk
   read/written, free space, network in/out, Wi-Fi margin, power, energy in Wh,
   chip temperature, battery, sleep locks.
4. **One page per detected period** — sustained load, memory pressure, heat.
5. **Appendix** — cumulative contributors over the whole period.

Pagination is computed before anything is drawn, so nothing is ever cut off.
Tables are landscape, timelines portrait. Reports can be **anonymised** (third-
party app names replaced by generic identifiers, system components keep theirs)
and **password-protected**.

CSV export is available for anyone who wants the raw numbers.

---

## Two tiers of measurement

**Tier 1 — no privileges, nothing to install.** Load per core cluster, GPU,
memory, swap, disk, network, thermal state, chip temperature, Wi-Fi quality,
sleep locks, battery, and the processes responsible for all of it. Public APIs
only.

**Tier 2 — watts and energy per process.** The only measurement where macOS
attributes consumption to an application rather than leaving it to be inferred
from processor time. It requires a small privileged component, because Apple's
`powermetrics` requires root.

That component:

* runs `powermetrics` once and reads its stream;
* keeps the last reading in memory;
* answers Tacho and only Tacho — the connection verifies the caller's signature.

It has **no network access, no telemetry, writes nothing to disk, and never
reads the contents of your files**. Its source is in [`Helper/`](Helper) — two
files, ten minutes to read.

Tacho never installs it silently. A badge in the window says which tier is
active; clicking it explains what tier 2 adds and leads to the full explanation
screen, and only then to the install button.

---

## Nothing leaves your machine

* **No network permission is requested**, by the app or by the privileged
  component.
* **No telemetry, no analytics, no account.**
* Everything lives in one SQLite file in `~/Library/Application Support/Tacho`.
  The Settings panel shows its size and reveals it in the Finder.
* Crash reports are **counted, never read** — only their filenames are looked
  at.
* Startup items are **counted, never listed**.
* Nothing is ever emailed without you pressing send.

Retention is yours to choose: 30, 90, 180 days or a year. Older data is folded
progressively — to the minute beyond 24 h, to five minutes beyond a week — so a
year of history stays a few megabytes.

---

## Three languages

The interface ships in **English**, **French** and **Spanish**, and can be
switched in Settings without touching System Settings. A Mac set to any other
language gets English.

The change takes effect on the next launch, and Tacho offers to restart itself.

---

## A guided tour on first launch

Seven areas that look nothing alike are hard to read cold. On first launch, each
one is lit in turn while the rest dims, with an arrow and three sentences
explaining what it is for. It can be skipped at any point and replayed from
Settings.

---

## Building it

```sh
xcodegen generate
xcodebuild -project Tacho.xcodeproj -scheme Tacho -configuration Debug build
```

`project.yml` is the source of truth; `Tacho.xcodeproj` is generated and not
versioned.

```sh
./Scripts/check.sh        # static analysis, build, warnings, 58 tests
./Scripts/release.sh      # Release build, Developer ID signed and verified
./Scripts/sync-strings.sh # update the string catalogue from the code
```

A release build must be signed with a **Developer ID Application** certificate:
macOS refuses to register the privileged component otherwise, with an error that
names no cause. `Scripts/release.sh` enforces it and checks the result.

### Testing

Fifty-eight tests across seven suites: measurement correctness (including the
mach time-base conversion that made every CPU figure forty-two times too large
until it was caught), storage and migration, robustness, rendering — compared
against reference images — the privileged tier, the translations, where a lost
format placeholder is checked for in all three languages, and the animated icon,
whose frame rate is held to a ceiling by test.

---

## Licence

MIT — see [LICENSE](LICENSE).

Tacho is a Blanc-Conseil project.

## Branch protection

To prevent accidental changes, the main branch is protected: updates go through a pull request, and deletion or force-pushing is blocked. This is a safety measure only. It does not change the project's terms, access to the repository, or anyone's ability to propose contributions.

## Protection de la branche principale

Pour éviter les erreurs accidentelles, la branche principale est protégée : les modifications passent par une pull request, et sa suppression ou la réécriture forcée de son historique sont bloquées. C'est uniquement une mesure de sécurité. Elle ne modifie ni les conditions du projet, ni l'accès au dépôt, ni la possibilité pour chacun de proposer des contributions.
