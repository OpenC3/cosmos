# Graph downsampling: implementation plan

Status: agreed, for v8.0.0. Temporary, like the other documents in this folder.

## Goal

A graph loads in well under a second at any time range and any packet rate, and still shows
every spike.

Today the history of a graph is every stored row. The controller dashboard (12 items at 250
packets a second) was measured on a real DualSense:

| Range | Before #4660 | #4660 | Prototype of this plan |
| --- | --- | --- | --- |
| 5 minutes | 4.4 s, 70 MB | 1.8 s, 70 MB | 0.05 s, 1.5 MB |
| 30 minutes | 24.5 s, 410 MB | about 9 s, 410 MB | 0.2 s, 1.8 MB |
| 24 hours | not tried | not tried | 0.7 s, 0.2 MB |

These are server times. The prototype sends rows in today's format. Its 24 hours only held 16
hours of data. For the item checked (`GYRO_X`), the highest and lowest values over 24 hours were
the same as in the full data. The browser's part is small already: 0.6 s of work for 5 minutes.

## How it works

The time range is cut into 1,000 slices. For each slice and item the database returns the
lowest and the highest value and when they happened. They are sent as two rows in the order
they happened, so a line drawn through them covers the same pixels as the full data.

```sql
SELECT ts, first(tl), last(tl), count(),
       min(X), max(X), arg_min(tl, X), arg_max(tl, X), ...
FROM (SELECT PACKET_TIMESECONDS ts, PACKET_TIMESECONDS::long tl, X, ... WHERE ...) timestamp(ts)
SAMPLE BY 300T ALIGN TO CALENDAR
```

The subquery is needed: without it QuestDB reports a duplicate `PACKET_TIMESECONDS` column.
A slice with one row is sent as that row, so slow packets are unchanged.

## Changes

### 1. Streaming API

Two new fields in `add`, only used together with `start_time`:

- `sample_interval`: seconds per slice, at least 0.001.
- `sample_type`: `RANGE` (default, lowest and highest) or `LAST` (the last row of each slice).

- They only apply to stored `DECOM` items. Live data still arrives packet by packet.
- A sampled request always starts in the TSDB. Short ranges are read from Valkey today, where
  every message has to be decoded: 90 seconds took 1.4 s. The bridge to Valkey then covers the
  last few seconds as it does now.
- The newest row in the range is always sent in full, so the newest value of a packet which has
  stopped is the real one and not the low or high of its slice.
- Text, block, array and calculated time items can't be sampled. They are read in full, in the
  same request.
- `time_type: RECEIVED` with `sample_interval` is an error for now.
- `REDUCED_MINUTE` and the others stay as they are. Their slices are fixed, and they fall back to
  raw values for items with text states, which a graph must not do.

Where: `QuestDBClient.build_sampled_query` (Ruby only, Python has no streaming queries),
`LoggedStreamingThread`, `StreamingApi#add`, and the `add` and `read_all` methods of
`web_socket_api.rb` and `web_socket_api.py`. Docs: `web-socket-api.md`.

### 2. Dashboards

- `SeriesStore` keeps a separate series for each key and sample type, and asks for slices of the
  time range divided by 1,000.
- Live points are merged into the same slices in the browser: lowest, highest, and the newest
  value while the slice is open. Otherwise a dashboard left open would fill up with every packet
  again. Memory per item is then the same for any rate.
- Panels say what they need through a new `sample` option of `useTlmSeries`:

| Panel | `sample` | Why |
| --- | --- | --- |
| Graph, Stat, Humidity, Temperature | `RANGE` | Draw a line |
| Earth Position | `LAST` | Latitude and longitude have to be from the same row |
| Aggregate | `ALL` | Average, count, median and percentile need every sample |
| Custom panels | `ALL` unless they set it | They may calculate with the values |

- Playback loads its first window through the same request, with an end time. It uses
  `get_tlm_values` now (2.0 s and 15 MB for the same 12 items and 122,000 rows). Its small steps forward stay as they are.

Docs: `custom-panels.md` (the option, and `RANGE` for anything which draws a line) and
`dashboards.md` (the note on hovering below).

## Decisions to review

1. **1,000 slices for every graph**, whatever its width. That is 2,000 points per line. 2,000
   slices took 0.06 s and 2.9 MB for 5 minutes, so it can be raised later.
2. **Hovering shows the lowest or highest value of the slice** under the mouse, within 0.3
   seconds of it at 5 minutes and 1.8 seconds at 30 minutes.
3. **Aggregate panels still load everything**, so their results don't change. A dashboard with a
   graph and an Aggregate panel of the same item loads both. QuestDB's own percentiles aren't an
   option: they failed on this data because of its negative values.
4. **Live data isn't reduced on the server.** Only the browser keeps less of it.

## Tests

- Specs: the query, slices with one row and with many, order of the two rows, newest row, items
  which can't be sampled, short ranges starting in the TSDB, and no lost rows between stored and
  live data (the check used for #4660).
- Vitest: merging live points into slices, a spike staying visible, a slice which is part stored
  and part live, late points, changing the range, and one key used with two sample types.
- Against the real controller: extremes per slice compared with a full read, load times for the
  ranges above, and data which stops.
- Browser: the same dashboard drawn from full and from sampled data, compared as pictures.

## Not in this PR

- Telemetry Grapher and Data Viewer. Grapher zooms into its data and has its own limits on
  points, so it needs its own design. It can use the same fields.
- Reducing live data on the server.
- Aggregate statistics from slices. Minimum, maximum, average, count, sum and standard deviation
  can be exact that way, but not median and percentile.

## Order

One PR, stacked on #4660 because it changes the same code, in three commits: the streaming API
with its docs, the graphs, then playback.
