<!--

This source file is part of the My Heart Counts iOS open-source project

SPDX-FileCopyrightText: 2026 Stanford University and the project authors (see CONTRIBUTORS.md)

SPDX-License-Identifier: MIT

-->

# Participation statistics

Participation statistics and health achievements read the shared `StatsStore` layer described in [StatsQueries.md](StatsQueries.md). The HealthKit calculator maintains these additional version-zero metrics at `users/{uid}/stats/{metricId}/months/{yyyy-MM}`:

| Metric ID | HealthKit type | Entries | Unit and value |
| --- | --- | --- | --- |
| `active-energy` | Active energy burned | `hourly` | `kcal`, `sum` |
| `walking-running-distance` | Walking/running distance | `hourly` | `m`, `sum` |
| `flights-climbed` | Flights climbed | `hourly` | `count`, `sum` |
| `resting-heart-rate` | Resting heart rate | `samples` | `count/min`, individual `value` |
| `workouts` | Workout | `samples` | `s`, `value` and `duration` contain active duration in seconds |
| `electrocardiograms` | Electrocardiogram | `samples` | `count`, `value` is `1` |

All quantities use their HealthKit type's canonical unit. Resting heart rate stores individual measurements so its average can be computed from measurements without averaging previously averaged buckets. Existing steps, exercise time, heart rate, and sleep documents supply the remaining health statistics.

Workout and ECG entries preserve event identity and timing:

```json
{
  "version": 0,
  "metric": "workouts",
  "samples": {
    "com.apple.HealthKit": [
      {
        "id": "healthkit:efc55c58-041a-4baa-a3af-c1a32a47ce09",
        "date": "2026-09-09T10:00:00+02:00",
        "endDate": "2026-09-09T10:45:00+02:00",
        "unit": "s",
        "value": 2400,
        "duration": 2400,
        "activityType": 37
      }
    ]
  }
}
```

`date` is the event start; `endDate` is its end. The event belongs to the month containing `date`, including events spanning midnight or a month boundary. Event timing does not use the `start`/`end` fields reserved for aggregate buckets. Workout `duration` preserves `HKWorkout.duration`, excluding pauses, rather than assuming it equals the elapsed wall-clock span. `activityType` is the unsigned raw value of `HKWorkoutActivityType`.

ECG entries omit `duration` and `activityType`. Their summary does not contain waveform data or classification. Both event types carry `healthkit:<lowercase UUID>` in `id`, preserving output identity across monthly recomputations. The decoder also accepts the previous `provenance.observationID` field when `id` is absent; new writes do not emit provenance. IDs do not deduplicate entries or establish independence between sources. Simultaneous events from different sources compete under the source policies in [StatsAggregation.md](StatsAggregation.md); same-source events and events at different instants remain distinct. [MHCDataSpec.md](MHCDataSpec.md#entry-shapes) defines the canonical wire-format contract.

All additional metrics retain the calculator's enrollment-aware history, with at least twelve months of chart coverage. Event updates reread and replace the full HealthKit contribution for the event's month. Empty reads clear previous entries only when the anchored update includes deletion evidence, and query anchors advance only after successful uncancelled persistence.

Participation queries use automatic source selection and subscribe while the statistics view is visible. Each incoming metric snapshot replaces the previous one, so backfills, corrections, and deletions update the displayed totals without accumulating duplicates. When the view starts observing again, for example after switching tabs, each metric keeps its previous value until its first new snapshot arrives. Foreground, calendar-day, and significant-time changes refresh the query bounds. Missing, failed, or malformed health reads remain unavailable rather than displaying zero. Daily quantity requests include today's complete bucket bounds because a current-hour bucket already contains only the activity recorded so far. Shifted calendar boundaries may be proportionally approximated; heartbeat estimates integrate only recorded hours, and sleep sessions crossing the enrollment boundary are proportionally clipped. Event queries require both endpoints inside the requested range.

The Engagement section doesn't read the stats documents, except for ECGs. The number of completed tasks, surveys, and articles comes from the trigger events in the achievements state (`complete-task`, `complete-questionnaire`, and `read-article`), which is synced to Firestore and therefore survives the app being reinstalled. `complete-questionnaire` also includes the surveys answered on the Heart Health dashboard. Task completions on the device, including those up to two weeks ahead of time, are recorded as they happen, and past ones once per launch. If the on-device scheduler knows of more completions than the trigger events, its number is shown instead. Skipped tasks (outcomes with a `skipReason`, i.e. ECG tasks of participants who said they can't record ECGs) count in neither. Without a paired Apple Watch, the ECG tile is only shown if the participant has ECGs. The lists behind the tiles, and which tasks are offered again after a reinstall, still depend on the scheduler only. The number of walk and run tests comes from the results stored in Firestore, so it includes tests that weren't scheduled. Tapping a tile opens the activity's open and completed tasks, or starts the activity. A count of zero is replaced by a prompt to do the activity; a count that isn't known (yet) is shown as "—". For ECGs, an empty result only counts as zero once the server has confirmed it.

Achievement listeners consume exact daily step totals and chronological ECG recordings. Each threshold retains its earliest qualifying date, including when older data arrives after a newer personal best. Earned achievements remain unlocked after corrections or deletions. Listener results and participation refreshes are scoped to their account, backend, study enrollment, and session; obsolete results cannot populate a new account.
