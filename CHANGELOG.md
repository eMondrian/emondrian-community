# Changelog

One release is one state of `docker-compose.yml`: the server image, the modules in `modules/`, the web tools and the entry page. Releases are tagged by date (`2026.10.18`; a second release on the same day is `2026.10.18.1`), and each tag has a GitHub Release with the section below.

To upgrade to any release:

```bash
git pull
docker compose pull
docker compose up -d --build --remove-orphans
```

`--build` rebuilds the services built from this repository (the authentication gateway, its
configuration step and the personal-token service); without it they keep running the previous
release's code next to the new server. `./setup.sh` (Windows: `windows-setup.ps1`) does the same.

## 2026.12.30

Server `10.0.151` · modules `0.0.0.168` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

Only the server image changes. No settings change.

**MDX written by hand or by another program can show other numbers than before if it uses the minus sign on sets. The new ones are right; the old ones came without a message.** The queries Excel and Power BI sent in our tests give the same results as before.

- **`A - B` in a subselect is a set difference.** In `FROM (SELECT ({[Product].[Drink], [Product].[Food]} - {[Product].[Drink]}) ON 0 FROM [Sales])` the server read the minus as "all but these" and ignored the second set, so it gave the numbers of Non-Consumable instead of Food. `Except(A, B)` was right before.
- **"All but these", `-{...}`, now works everywhere.** It was right only as the whole set of a subselect. In braces (`{-{[Product].[Drink]}}`), inside another function, on an axis, in `WHERE` and in `Sum` or `Count`, the minus did nothing and you got Drink itself. It now gives all the other members: for `-{[Product].[Drink]}` the other families, and for `-{[Product].[Drink].[Dairy]}` the other families and the other departments of Drink, so that their sum is the total without the set. Outside a subselect it takes members, not tuples; a set of tuples there now gives an error.
- **"All but" a `CrossJoin`, a `Filter` or all members, in a subselect.** `-CrossJoin({[Product].[Drink]}, {[Gender].[F]})` left out all of Drink and all women; it now leaves out only the women's Drink. `-Filter({a list}, ...)` could be empty, and `-[Product].[Product Family].Members` gave everything instead of nothing.
- **A manager's own rows in a subselect.** `FROM (SELECT {[Employees].[Sheri Nowmer].DataMember} ON 0 FROM [HR])` gave the whole team; it now gives the manager's own value.

## 2026.12.29

Server `10.0.150` · modules `0.0.0.168` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

Update the server image and the modules together: modules `0.0.0.168` need server `10.0.150`. No settings change.

**Some reports will show other numbers than before, mostly those with hand-written DAX measures. The new ones are right; please compare your important reports after the upgrade.** Most of these errors gave no message.

DAX (Power BI):

- **A share of all with one value selected in a slicer.** `DIVIDE([y], CALCULATE([y], ALL(column)))`, where `[y]` is a measure defined in the report, counted the selected value once per value of the column, so the share was wrong.
- **Variables.** `VAR a = [m] RETURN COUNTROWS(FILTER(ALL(column), [m] > a)) + 1` read `a` again on every row, so every rank was 1. A variable is now calculated once, where it is defined.
- **`ALL`, `KEEPFILTERS` and `VALUES` inside `CALCULATE`**, also in measures that read other measures, `TOPN` and `SUMMARIZE` inside a measure, and counts under a page filter.
- **`SELECTEDVALUE`, `HASONEVALUE` and `COUNTROWS(VALUES(...))`** in the rows of `ADDCOLUMNS`, `FILTER` and `SUMX`: a row is not a filter, as in DAX.
- **Tables inside a formula:** `GENERATE`, `SUMMARIZE`, `TREATAS`, `CALCULATETABLE` and table variables kept too few or too many rows.
- **A value filter with `KEEPFILTERS`** did not see another value filter inside it, and kept wrong rows.
- **Blanks:** a blank counts as 0 when a formula compares it with a number.
- **Rounding:** `ROUNDUP`, `ROUNDDOWN`, `FLOOR` and `CEILING` could be one step off (`ROUNDDOWN(77811.43, 2)` gave 77811.42), and `ROUNDUP(x, 2)` was wrong from about 21.5 million on. `ROUND` of a negative half now rounds away from zero.
- `"text" & [measure]`, `SWITCH(TRUE(), ...)` and `ISBLANK` of any expression work in more places.

MDX (Excel) and the server:

- **Sets inside a formula under a subselect**, for example a count with `Filter` or `TopCount` over members outside the selection, could be cut to the selection.
- **Subselects** (`FROM (SELECT ...)`) with a set such as `[Product].[Drink].Children`, or members of several parents, could read too much or too little.
- **Functions:** wrong results or errors in some uses of `Rank`, `Descendants`, `DrilldownLevel`, `CASE`, `Int`, `Fix` and `CInt`, and in `CInt` or `CDbl` when the values were not in the cache yet.
- **"Failed to load all aggregations after 10 passes"** on virtual cubes is fixed.
- **Opening a session on a busy server** could fail while another session was closing.

Known limitations:

- `COUNTROWS` of an empty table is 0; in DAX it is blank.
- `NON EMPTY` leaves out rows where only a formula has a value, and `[m] + 0` over two columns shows only the combinations with data.
- Some rare combinations are still wrong: a measure with `ALL`, or a share of the parent, that is called with `KEEPFILTERS` on the same or the child column; a ratio with `KEEPFILTERS` over several values, called with `VALUES`; `HASONEVALUE` of a column where `KEEPFILTERS` leaves two values; `CALCULATE(v + [m], ...)` with a filter that leaves nothing is blank instead of `v`; `COUNTROWS(SUMMARIZE(...))` in a row without `CALCULATE`.
- Four shares nested in each other can fail once with "more than 12 iterations" right after a start; the next try works.

## 2026.12.28

Server `10.0.148` · modules `0.0.0.166` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

Only the server image changes. No settings change.

- **`Val` of a text without a number is 0** (MDX), as in VBA. It failed with "NumberFormatException: empty String". A formula such as `Val(Format([Measures].[Store Sales], "0"))` could therefore end the whole query when it was used in `Order`, `Filter` or `TopCount` and several members were selected in `WHERE`, or when it divided one measure by another. Summed over many members, it failed with "Query required more than 12 iterations". No query showed a wrong number because of this. If you wrote `Val("0" || ...)` to avoid the error, it can stay.

**A note on 2026.12.27, for cubes with `EXISTING` in a formula.** When several bars are selected in a Power BI chart with a legend and the selection is a full combination of its values, for example April and October of one year, the server now applies it as one filter per column. Totals are the same. But a calculated member that uses `EXISTING` on one of these levels, such as `Count(EXISTING [Time].[Month].Members)`, no longer sees the selection and counts all months of the year. Please check such formulas after an upgrade from 2026.12.26 or older.

## 2026.12.27.1

Server `10.0.147` · modules `0.0.0.166` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

Only the server image changes. It matters for the FoodMart sample on the bundled HSQLDB database; catalogs on ClickHouse, PostgreSQL or other databases are not affected. No settings change.

- **HSQLDB `2.7.4`** (was `2.3.2`). A query that runs out of time or is cancelled is now stopped in HSQLDB too. Before, the database went on until the statement ended, and could block other queries. The new version also closes the known vulnerability CVE-2022-41853.
- **Views on HSQLDB:** newer HSQLDB versions take minutes for a filter on a column of a view. The server now writes such a view in a form that avoids this. This also helps if you connect your own HSQLDB database from version 2.3.4 on.

The time limits themselves are the same: `mondrian.rolap.queryTimeout` for XML/A, and `timeoutSeconds` in the request for REST (300 seconds if you don't set it).

## 2026.12.27

Server `10.0.146` · modules `0.0.0.166` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

Update the server image and the modules together: modules `0.0.0.166` need server `10.0.146`. No settings change.

**Some reports will show other numbers or more rows than before. The new ones are right; please compare your important reports after the upgrade.**

- **A measure after `ValidMeasure` in the same formula was calculated for the total.** `ValidMeasure(A) + B` and `IIf(ValidMeasure(A) > 0, B, NULL)` gave B's total over the dimensions that A's cube does not have; `B + ValidMeasure(A)` was right. This affected virtual cubes only, in MDX and in DAX, without an error message. A `ValidMeasure` in a calculated member of its own was not affected.
- **Columns and slicers without a link to a measure's facts** (DAX, Power BI). A visual with such a column shows all its rows, as in Power BI, also under a highlight; it had too few or none. A slicer on an unlinked table no longer makes the visual blank, and `CALCULATE` with such a filter gives the total. Up to 50,000 combinations of the row columns are tried when a measure ignores a filter of the visual; above that, only the combinations with facts under the filter are shown, and the server log has a warning.
- **Measures that change the filters beside a Top N or a value filter** (DAX). Shares and totals (`ALL`, `REMOVEFILTERS`, `CALCULATE`, `KEEPFILTERS`) were blank, failed or left out rows when a column not shown had a value filter; a value filter was tested again in each cell; subtotal rows were missing.
- **Top N by a measure that ignores a slicer** (DAX) ranked with that slicer still applied, or ranked members that another slicer excludes, so the visual had the wrong rows, too few or none.
- **Several bars selected in a chart with a legend** (DAX, Power BI: a filter over pairs of two columns). A measure that sets, frees or keeps one of the two columns (`ALL`, `CALCULATE(..., quarter = "Q3")`, a share of the total) lost the selection on the other one: cards, and charts by one of the two columns, showed wrong numbers without a message. Such a selection over three columns could run for minutes, and a cube measure that reads `CurrentMember` failed under it. Subtotal and total rows also showed wrong numbers for such measures, and so did a measure that sets one of the two columns to a single value.
- **A `FILTER` over columns of two tables without a measure** (DAX) could join the fact table without a condition. On the bundled FoodMart database it blocked the server for minutes. Up to 1,000,000 combinations are now filtered in memory.
- **Totals under a slicer inside a value filter**: a value filter on a total could keep no row (MDX and DAX).
- **A Top N by a measure with `KEEPFILTERS`** was ignored without a message, or failed.
- **A `VAR` with the name of a measure** took the measure's place in `[name]`.
- **Three subtotal columns without facts** no longer fail with "Tuple length does not match arity".
- **Subtotals over two columns** no longer fail with "Couldn't find level (All) in tuple" when a measure reads a base cube linked to neither column.
- **Faster:** a share of the total under a slicer on the same table (OnTime, tail numbers: 0.2 s instead of 22 s).
- **REST:** a query that the engine refuses answers `422 QUERY_ERROR` with the message.

Known limitations: `SELECTEDVALUE` on a card under a value filter is blank. In a hand-written DAX query, a value filter beside a list filter that it does not repeat inside is calculated under that list (Power BI Desktop always repeats it). A "contains" filter on an unlinked table still blanks the unlinked measure when the query has a linked one too. In MDX (Excel), `NON EMPTY` over two crossed fields can leave out rows of a `ValidMeasure` measure whose cube lacks one of them.

## 2026.12.26

Server `10.0.145` · modules `0.0.0.165` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

**Power BI: more filter, Top N and total row fixes. Some of your numbers may change**, because the earlier ones were wrong. Update the server image and the modules together: modules `0.0.0.165` need server `10.0.145`.

**Values that can change**

- **Several filters on one visual.** Filters that share a column, or two filter tables of which one holds columns of the other, could be ignored without a message, and the numbers were too high.
- **A list filter next to a Top N or a value filter on the same column** did not reach a value filter on another column.
- **Top N** shows all rows that tie for the last place, as Power BI expects, so it can show more than N rows. A filter inside a Top N or a value filter now only decides which rows are chosen; it no longer changes the numbers shown.
- **Totals.** Subtotals of a matrix under a measure filter or a Top N, a quarter's total and the grand total could be missing or wrong.
- **Colour scales** (`MINX`, `MAXX`) were wrong under a filter that has nothing to do with the measure's cube.
- **`= ""`** also finds blank values.
- **`TREATAS`** works with columns of several tables.

**Blank values in slicers.** A missing value is now sent as blank, not as the text `#null`. If a saved report has `#null` ticked in a slicer, tick (Blank) once more and save it.

**MDX and Excel**

- A set in a query that overrides the set in the `WHERE` clause could return wrong rows, or stop with an error.
- `Head` and similar functions could take the wrong member from a set written in its own order.
- `NON EMPTY` removed rows it should keep when the query has sets inside `Generate`, `Extract` or `Exists`.
- Nested `Generate`, and a dimension with the same name as its cube, now work.
- The error "Failed to load all aggregations after 10 passes" had three causes; all are fixed.

**One server for everything.** XML/A (Excel, Power BI), MCP and REST now run on one engine server.

- A catalog with `sharedSession="true"` keeps one copy of its values for all of them. Before, there were two.
- The limit of 20 queries at the same time (`mondrian.rolap.maxQueryThreads`) now counts all of them together.
- MCP's `save_catalog` works also when no other catalog can be reached.
- The metrics for running queries count the queries of all clients.

**REST:** when all database connections are in use, the answer is now `503` with the code `SERVER_BUSY`. Repeat the query a moment later. It was `502` before.

**FoodMart sample:** the bundled HSQLDB database could return too few rows, or none, when many queries ran at the same time. This is fixed. Other databases were not affected.

**Known limit:** a query with a distinct count that needs more than 1,000 conditions stops with an error that names the limit.

`NOTICE` now also names the REST module, and says what needs a license key. No settings change.

## 2026.12.25

Server `10.0.143` · modules `0.0.0.163` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

**Power BI: many filter, slicer, date and total row fixes. Some of your numbers may change**, because the earlier ones were wrong. Update the server image and the modules together: modules `0.0.0.163` need server `10.0.143`.

**Values that can change**

- **Ratios and other calculated measures under a filter inside a measure** (`CALCULATE`). They could be added up, or combined in the wrong way. The formula is now calculated once for everything the filter keeps.
- **Colour scales, counts and iterators** (`COUNTROWS`, `MINX`, `MAXX`) ignored the filters of the table they went over.
- **Total rows of period measures.** With one quarter or month chosen, and the same column on the rows, the total of a growth or year-to-date measure ignored the choice. It now shows the chosen period, like the row above it.
- **`ISINSCOPE` in a measure that the report defines itself** was always false, so every row was treated as a total.
- **Filters on two columns of one table joined by "or"** could be checked against the wrong column and return wrong rows.
- **Value filters** removed every row when the measure asks what is selected.

**Slicers and tables**

- A slicer or table over several columns of one table now lists all their combinations, also those without data. These lists can be longer than before.
- A slicer with more than 100 entries no longer fails when you scroll.
- Small multiples: the queries that Power BI Desktop sends for them now work.
- Two filters on the same column, for example a highlight and a visual's own filter, no longer give an error.

**Dates**

- Date columns are sent to Power BI as real dates, not as text. The "between", "before" and "after" slicers work on them.
- Filters on a date and time key work on ClickHouse. They failed before.
- New in DAX: `dt"2026-12-25"`, `TIME`, date arithmetic in days, `ISONORAFTER`, `ISAFTER`, and `MIN` and `MAX` of a date column or of two values.

**FoodMart sample**

- The bundled database has an index that was missing. A slow query took 3.1 seconds and now takes 0.07; four at once took 44 seconds and now take 0.4.
- `Profit Growth` by the columns Quarter and Month compares with the period before. It was always 0. By week it still shows 0.

No settings change.

## 2026.12.24.2

Server `10.0.142` · modules `0.0.0.162` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

**Fixed: a drillthrough on a manager returned only the manager's own rows.** In a parent-child hierarchy, such as `Employees` in the FoodMart HR cube, the cell of a manager counts the whole team, but its drillthrough listed only the rows of the manager. It now returns the rows of the manager and everyone below, so the rows add up to the cell. In FoodMart, Derrick Whelply's salary cell is 36,494.07: the drillthrough gave 12 rows (432) and now gives 7,236 rows (36,494.07).

- The list can be much longer than before, so `MAXROWS` may now cut it.
- To get only the manager's own rows, use the manager's `.DataMember`, or filter by the flat attribute, for example `Employee Id`.
- Cell values and totals are unchanged.

No settings change.

## 2026.12.24.1

Server `10.0.141` · modules `0.0.0.161` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

**Fixed: `DRILLTHROUGH` with `MAXROWS` could return different rows each time.** Release 2026.12.24 applied the limit before sorting on ClickHouse and PostgreSQL. If a cell had more rows than `MAXROWS`, the rows could change from one run to the next. The server sorts first again, as in every earlier release, so the same query returns the same rows. Cell values and totals were not affected. If you installed 2026.12.24, install this release.

- Sorting needs little memory when `MAXROWS` is moderate. On ClickHouse 26.8, a drillthrough of 1,000 rows from a table of 182 million rows used 75 MB and took 1.4 seconds.
- If a drillthrough runs out of memory ([#4](https://github.com/eMondrian/emondrian-community/issues/4)), check for a very large `MAXROWS`, or for dimensions that the schema builds by scanning the fact table. Separate dimension tables (a star schema) avoid the second.

No settings change.

## 2026.12.24

Server `10.0.140` · modules `0.0.0.160` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

**Changed: a filter on a manager now counts the whole team. Your numbers may change.** This applies to parent-child hierarchies, such as `Employees` in the FoodMart HR cube. When Excel or Power BI filtered a report by a manager, the total had only the manager's own row. It now has the manager and everyone below, as Microsoft documents for Analysis Services. In FoodMart, a filter on Derrick Whelply gave a salary of 432 and now gives 36,494.07 for 603 employees.

- A saved Excel workbook shows its old numbers until it is refreshed.
- To get one person without the team, filter by the flat attribute, for example `Employee Id`.

**Fixed: levels of a parent-child hierarchy in Excel.** Expanding or collapsing a whole field, hiding a level, and label and Top N filters on a level failed with an error or gave wrong results. The server now describes these levels the same way in its metadata and in its answers.

**Fixed: members of ragged hierarchies.** Where a level is skipped, for example a store without a state, the server could name a parent that it did not list. Every listed member now has a listed parent and is found by its own name.

**Fixed: some filters could block the server.** A label filter on a parent-child hierarchy could leave a query waiting forever, and every later query on that hierarchy waited too.

**Fixed: replaced schemas stayed in memory.** After the fix in 2026.12.23.6, a schema whose calculated members or named sets were used in queries could still be kept after a reset of a shared catalog, or after a session closed. It is now freed.

**Reverted in 2026.12.24.1: `DRILLTHROUGH` with `MAXROWS` sorted the whole cell** ([#4](https://github.com/eMondrian/emondrian-community/issues/4)). On ClickHouse and PostgreSQL the database read and sorted every row of the cell to return the first few. The limit is now applied first, and only those rows are sorted. On a table of 16 million rows, a drillthrough of 1,000 rows now reads about 2 million rows instead of 16 million. If the cell has more rows than `MAXROWS`, the database chooses which ones you get, and they can differ between runs.

**Fixed: setup scripts on macOS.** Turning authentication on and loading the OnTime sample used options that the `sed` and Bash of macOS do not have. The authentication gateway also builds without BuildKit now. These fixes have not been tried on a real Mac yet: please report anything that still fails.

No settings change.

## 2026.12.23.6

Server `10.0.139` · modules `0.0.0.159` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

**Fixed: resetting a shared catalog left its old schema in memory.** Each `REFRESH CUBE` or `ClearCache` on a catalog with `sharedSession="true"` kept a copy of the replaced schema until the server was restarted, if the schema has calculated members or named sets. Memory use grew with every reset. The replaced copy is now freed. If you reset shared catalogs regularly, for example after each data load, install this release; the restart also frees the copies left so far. Server versions `10.0.136` to `10.0.138` are affected.

**Fixed: monitoring kept unused schemas in memory.** Reading `/metrics` counted as using every loaded schema, so schemas that nobody had queried for a long time were never freed.

No settings change.

## 2026.12.23.5

Server `10.0.138` · modules `0.0.0.158` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

**Fixed: a formatted number could show another cell's text.** When several queries ran at the same time, the formatted text of a cell could be wrong if its format was `General Number` or empty. The value itself was always right. Every format now works on a copy of its own.

**Fixed: a date in SQL for Microsoft SQL Server could be another query's date.** Queries running at the same time shared one date formatter, so a condition on a date could be sent with the wrong day. Other databases were not affected.

**New, off by default: compressed answers for Microsoft clients.** The server can compress XML/A answers for clients that offer it. This helps when the client is far from the server or its connection is slow: a 3.1 MB answer was sent as 79 KB. It does not make the queries themselves faster. To turn it on, add this option to the `JAVA_TOOL_OPTIONS` line in `.env` and run `docker compose up -d`:

```bash
JAVA_TOOL_OPTIONS=-Dmondrian.xmla.CompressResponses=true
```

- Tested with the Power BI Service, Power BI Desktop and ADOMD.NET 19.120.4.
- Clients that do not offer it get plain text, as before. To turn it off, remove the option and run `docker compose up -d` again.

## 2026.12.23.4

Server `10.0.137` · modules `0.0.0.157` · OLAP Client `1.2.3` · Dashboard `0.3.5` · Chat `0.2.0` · entry `1.6.1`

**New: a right that only resets a shared cache.** The commands that reset the common session of a catalog with `sharedSession="true"` (`ClearCache` and `REFRESH CUBE`, see 2026.12.23.2) needed `mondrian.security.database.manage`, which also lets its holder change catalogs and data sources. The account of a job that loads data can now have only the reset, with one line in `auth/security/security.properties`:

```properties
mondrian.security.cache.reset=load-job
```

- `database.manage` includes the new right, so administrators need no new line.
- Without the line nothing changes: `database.manage` alone decides, as before.
- **Upgrade first, then add the line.** An older server refuses every server right when the file holds a line it does not know, and an older Dashboard is left without administrators. Before going back to an older release, remove the line.

**Fixed: a refusal names the right file.** With authentication on, the message about a missing right told you to edit `mondrian.properties`, which the server does not read for rights then. It now names the security file.

## 2026.12.23.3

Server `10.0.136` · modules `0.0.0.156` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

The cube authoring guide that agents read over MCP (`get_cube_authoring_guide`) now explains the shared session of a catalog, new in 2026.12.23.2: when to use it, how to reset it, and which right to grant first. Nothing else changes. The server image is the same, so restart the server for the new modules: `docker compose restart eMondrian`.

## 2026.12.23.2

Server `10.0.136` · modules `0.0.0.155` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

**New: a catalog can share one session between all its users.** By default every session has its own cache, so a user sees the same numbers for a whole session and new data in the next one. That does not change. For a source that is recalculated from time to time, rather than live, set `sharedSession` on the catalog in `datasources.xml`:

```xml
<Catalog name="FoodMart" sharedSession="true">
```

Everybody on that catalog then uses one common cache, over XML/A, MCP and the REST API, and the database is asked once. Roles still apply to each user. After the source is recalculated, reset the common cache with an XML/A command; open sessions get the new data at their next query:

```xml
<ClearCache xmlns="urn:schemas-microsoft-com:xml-analysis"><Object><DatabaseID>FoodMart</DatabaseID></Object></ClearCache>
```

`REFRESH CUBE [Sales]` on such a catalog, and saving its schema, reset the common cache too. **The two commands need the right `mondrian.security.database.manage`. While that right is granted to nobody in particular, as in the default setup, every user has it**: grant it to your administrators before you share a catalog. A schema file edited by hand needs the command.

Also fixed: in rare cases a request failed with "No server instance has id", for example one visual of a Power BI page, when a garbage collection ran while its connection was being opened.

## 2026.12.23.1

Server `10.0.135` · modules `0.0.0.154` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

**Security fix. Upgrade if a role in your schemas uses `rollupPolicy="partial"`.** Such a role should see totals over its own members only. In two cases it got the total over everybody's data, through Excel, Power BI, MCP and the REST API alike:

- **The total row of a DAX table**, as in a Power BI table or matrix with totals.
- **Distinct counts over a set with a member the role sees only in part**, for example `Aggregate({[Department].[All Departments]}, [Measures].[Employees])` in MDX.

Members the role hides were not listed; it was the total that gave them away. Roles with the default `rollupPolicy="full"` show everybody's total by design and are unchanged. Earlier releases have both problems.

Also fixed for restricted roles:

- **`CALCULATE` with a filter on the restricted column** (and other calculated measures over `Aggregate`) returned no value or an error text, even for the role's own members.
- **A set of all the members a role may see** could get the total of their parent, hidden members included. It gets its own total now.
- A DAX query on a cube the user may not see always answers "cube not found".

## 2026.12.23

Server `10.0.134` · modules `0.0.0.153` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

**Some totals change with this release.** Three kinds of MDX query answered with wrong numbers and no error; they are right now:

- **`WHERE` with pairs of members**: a set such as `{([Gender].[F], [Marital Status].[S]), ([Gender].[M], [Marital Status].[M])}`, which names every member of both hierarchies but not every combination, returned the grand total. It now returns the total of its pairs.
- **`WHERE` with a member written twice** beside others counted that member twice in sums. It counts once. Repeating a single member, `{[Gender].[F], [Gender].[F]}`, no longer fails with "/ by zero".
- **Distinct counts over a set with a repeated member**, `Aggregate({[Gender].[F], [Gender].[F]})`, could get the number of another set in the same query, or fail with "Query required more than ... iterations".

Also in this release:

- **Memory of closed sessions**: with `mondrian.server.EnableSessionCaching=false`, the server kept the schema of every closed session that had run a query until it was restarted, and could run out of memory. The `mondrian.properties` files we ship set it to `true` and were not affected. If you mount your own `mondrian.properties` without that line, this release fixes it; we still recommend adding the line.

## 2026.12.22.3

Server `10.0.133` · modules `0.0.0.152` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

- **Power BI charts over a virtual cube** with a legend from a dimension that only some of its cubes have, under a filter on another column of the axis's own table, no longer come back empty.

## 2026.12.22.2

Server `10.0.133` · modules `0.0.0.151` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

- **Power BI visuals with a visual-level filter "measure is equal to a value"** on their own row field work again: the query failed with "Hierarchy ... appears in more than one independent axis".

## 2026.12.22.1

Server `10.0.133` · modules `0.0.0.150` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

- **Power BI tables grouped by a date** with totals work again: the server could not compute the blank date on a total row and the whole visual failed.
- **Totals under a visual-level filter**: when a table or matrix is filtered on its own row field by a value (Top N, "is not blank", a condition on a measure), its total now counts only the rows that pass the filter, as in Power BI. Before, the total counted every row.
- When the server cannot run the query it built for a DAX request, it now writes that query to the log, which makes such reports quick to diagnose.

## 2026.12.22

Server `10.0.132` · modules `0.0.0.149` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

- **Power BI hierarchy slicers expand**: a slicer over a hierarchy (Country > State > City, Year > Quarter > Month) can now open a node in Power BI Desktop and Service. The model now declares the two DAX capabilities Power BI needs for this ("Super DAX"), and the server answers the queries Power BI sends with them: the slicer's expand, cards under a selection, and matrices sent as one batch of two queries. Checked in Power BI Desktop: every report in our test set shows the same values as before. To switch the capabilities off for a client that misbehaves with them, start the server with `-Demondrian.dax.superDax=false`.
- **Conditional formatting** (background gradients, data bars) works with the new capabilities: the server answers Power BI's `GROUPBY` query for a value's range.
- **Grand totals of non-additive measures**: a table's grand total of a measure whose totals the database computes itself is now that total, the same number a card shows. Before, it could differ from the card.
- **Lighter server under many queries**: each query closes what it opened, is parsed once instead of twice, and no longer stays registered on the cached data it read; idle database and cache threads of a session now exit after a minute. Excel PivotTables with visual totals over a distinct count no longer rebuild their formulas once per row.

## 2026.12.21.1

Server `10.0.131` · modules `0.0.0.148` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

- **Faster sorting of tuples**: `Order` over a set of tuples with `BASC` or `BDESC` (what Power BI tables sorted by a value and `TopCount`-style queries use) now evaluates the sort value once per tuple instead of looking it up again in every comparison. On FoodMart, the top 5 of 30,843 customer and product-family pairs by Unit Sales went from 0.42 s to 0.12 s. The order is the same.

## 2026.12.21

Server `10.0.130` · modules `0.0.0.147` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

- **Calculated measures with `EXISTING` are much faster**: `Tail`, `Head` and `.Item` over `EXISTING <level>.Members` used to evaluate the set again in every cell; the server now evaluates it once for each context it depends on and reuses it for the rest of the query (as `Count` and the other aggregates already did). On FoodMart, such a measure over 10,281 customers in 552 cells went from about 0.3–0.4 s to under 0.02 s. Results are the same.
- **The Enterprise workload log carries ClickHouse's error code** for a failed statement (for example 241 for the memory limit), which the ClickHouse driver keeps on its own exception rather than on the standard one.

## 2026.12.20.1

Server `10.0.129` · modules `0.0.0.146` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

- **Faster queries with tracing on**: with statement text in traces (the default when tracing is enabled), every MDX and SQL statement is scrubbed of credentials and file names before it goes into a span. That scrubbing now takes time in proportion to the statement's length, and only the part a span keeps is scrubbed; long statements were spending seconds there. The MCP traffic log scrubs its entries the same way.
- **Less work per cell**: `ValidMeasure` in virtual cubes, member comparisons under `EXISTING` and similar functions, and the cancellation check during evaluation each do less per cell. Results are the same.
- **Failed SQL statements are easier to tell apart in the Enterprise workload log**: each carries its SQLState, the database's error code and the class of the underlying error, still without the database's message.

## 2026.12.20

Server `10.0.128` · modules `0.0.0.145` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

- **The engine describes every SQL statement it sends**: the fact or aggregate table, the columns as cube levels and how each was filtered, the measures with their aggregators, and the time and rows it took, without data values. eMondrian Enterprise's workload module writes these to a log and ranks them by cost for an AI agent (`workload_summary`), as the base for aggregation and projection advice. Without that module the engine prepares nothing, so queries run as before.

## 2026.12.19.2

Server `10.0.127` · modules `0.0.0.144` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

- **set_security accepts every right of the server**, including `dashboard.manage`: the MCP server takes the list of rights from the server itself.
- **read_shared_file:** AI agents read text files from the shared folder, up to 1 MB each, with the same right as `list_shared_files` (`database="read"`). `validate_schema` checks a schema file from the shared folder too (`xml="share:<path>"`).
- **list_source_credentials shows where each source is:** host, port and database, next to the variables a catalog uses.
- **install_driver looks up the SHA-256 on Maven Central** for `maven:` coordinates and shows it, so the person confirms it before the driver is installed.
- **generate_synthetic_catalog builds twins of schemas with time hierarchies without an All member and measures defined by an SQL expression**; such a measure becomes a stored column of the synthetic fact.
- **synthetic_catalog_status reports the cause and the step** when a generation stops.

## 2026.12.19.1

Server `10.0.127` · modules `0.0.0.143` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

A security release that includes everything in 2026.12.19. Run `./setup.sh` once after upgrading (Windows: `windows-setup.ps1`): it sets the ClickHouse passwords in `.env`. Until then the stack runs as before.

- **Network access follows authentication.** While authentication is off, a new installation listens on this computer only (`http://localhost`). `./auth/scripts/authentication.sh on` opens it to the network. When setup runs over SSH, or `PUBLIC_URL` names another host, it asks who will use the server. An installation's existing address stays as it is (`EMONDRIAN_BIND` in `.env`; README, Network access).
- **Data through the authentication gateway.** With authentication set up, XML/A, the REST and licence APIs, MCP and the logs answer requests that come through the gateway. `/health`, `/metrics` and the server's pages answer every caller. The Dashboard sends its checks with the signed-in user (`GATEWAY_ONLY`, set in the compose files). `-Dmondrian.security.directDataRequests=allow` serves direct requests from inside the stack.
- **Users outside every role.** In a schema that declares roles, a user whom no role names gets the schema's `defaultRole`, or no cube when the schema declares none. A schema without roles shows all its data to everybody. FoodMart declares `defaultRole="Everyone"`, which shows all of it. `-Dmondrian.security.noRoleNoAccess=false` gives users outside every role the whole schema.
- **Tighter role checks.** Session calculated members and sets created over XML/A, and filters on member names and keys in subselects and DAX, now respect the caller's role.
- **Stricter checks in the MCP tools.** SQL given to the source-checking tools is checked more strictly. Connection strings and schema paths registered through MCP are limited to supported databases, safe driver options and the `/WEB-INF/schema/` folder.
- **Administrative changes through AI agents need a server setting.** Changing a user's e-mail, adding someone to the administrators' group, writing server rights and switching authentication off are refused through MCP unless `-Demondrian.mcp.adminChanges=true` is set. Every MCP tool now says whether it only reads or may change something.
- **Dashboard links open a view-only session.** The browser keeps only a session for that one dashboard, which can only view it. A dashboard link contains your personal token: share it like a password.
- **The bundled ClickHouse has a password, and eMondrian connects with a read-only user.**
- **Fewer secrets in the server.** Each container receives only its own secrets, heap dumps are kept out of the logs folder, `read_logs` serves text logs only, and secret-looking values are masked in more forms.
- **What AI agents read is the administrator's choice.** Agents read a catalog's real data unless the administrator switches it, or the whole server, to its synthetic twin (`agentAccess`). Use synthetic data when the agent's model runs outside your network.
- **Chat `0.2.0`:** Chat asks before reading the server's logs or settings, and only links to this server are clickable in its answers.
- **PostgreSQL JDBC driver `42.7.4`.**

## 2026.12.19

Server `10.0.126` · modules `0.0.0.142` · OLAP Client `1.2.3` · Dashboard `0.3.4` · Chat `0.2.0` · entry `1.6.1`

A security release. Run `./setup.sh` once after upgrading (Windows: `windows-setup.ps1`): it sets the new ClickHouse passwords in `.env`. Until then the stack runs as before.

- **Tighter role checks.** Session calculated members and sets created over XML/A, and filters on member names and keys in subselects and DAX, now respect the caller's role.
- **Stricter checks in the MCP tools.** SQL given to the source-checking tools is checked more strictly. Connection strings and schema paths registered through MCP are limited to supported databases, safe driver options and the `/WEB-INF/schema/` folder.
- **Administrative changes through AI agents need a server setting.** Changing a user's e-mail, adding someone to the administrators' group, writing server rights and switching authentication off are refused through MCP unless `-Demondrian.mcp.adminChanges=true` is set. Every MCP tool now says whether it only reads or may change something.
- **Dashboard links open a view-only session.** The browser keeps only a session for that one dashboard, which can only view it. A dashboard link contains your personal token: share it like a password.
- **The bundled ClickHouse has a password, and eMondrian connects with a read-only user.**
- **Fewer secrets in the server.** Each container receives only its own secrets, heap dumps are kept out of the logs folder, `read_logs` serves text logs only, and secret-looking values are masked in more forms.
- **What AI agents read is the administrator's choice.** Agents read a catalog's real data unless the administrator switches it, or the whole server, to its synthetic twin (`agentAccess`). Use synthetic data when the agent's model runs outside your network.
- **Chat `0.2.0`:** Chat asks before reading the server's logs or settings, and only links to this server are clickable in its answers.
- **PostgreSQL JDBC driver `42.7.4`.**

## 2026.12.18.4

Server `10.0.125` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.3` · Chat `0.1.0` · entry `1.6.1`

Entry page `1.6.1` (was `1.6.0`): run `git pull`, `docker compose pull emondrian_entry` and `docker compose up -d emondrian_entry`. Everything else is unchanged.

- **Calmer Dashboard and Chat cards on the main page.** They still come first and are larger than the other tools, but without the orange frame and tint.
- **The cards say what a click opens.** The Dashboard card opens the dashboards built on this server and says how to get a new one: describe it in Chat, when Chat is on, or to your own AI agent.

## 2026.12.18.3

Server `10.0.125` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.3` · Chat `0.1.0` · entry `1.6.0`

Dashboard `0.3.3` (was `0.3.2`): run `git pull`, `docker compose pull dashboard` and `docker compose up -d dashboard`. Everything else is unchanged.

- **Undo and redo while viewing a dashboard.** Two buttons in the dashboard's header, or Ctrl/Cmd+Z and Ctrl/Cmd+Shift+Z, step back and forth through what you did: filters, drilling into a member, going back up the drill path, expanding and collapsing, sorting and swapping axes. Undoing a move up the drill path also brings back the members you had expanded. The history lasts while the dashboard is open.

## 2026.12.18.2

Server `10.0.125` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.125` (was `10.0.124`, engine `9.3.0-emondrian.122`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Fixed: a dashboard visual could fail with "Failed to load all aggregations after 10 passes; there's probably a cycle".** A dashboard sends its visuals' queries at once in one session. When one query's totals could be computed from data that another query was still reading, the first query waited for nothing, retried ten times in a few milliseconds, and gave up. Retry always worked. Such totals are now read from the database instead. The answers are unchanged.

## 2026.12.18.1

Server `10.0.124` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.124` (was `10.0.123`, engine `9.3.0-emondrian.121`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **New client sessions start faster.** Each XML/A session gets its own copy of a catalog's schema, so its results stay consistent for the whole session; that stays as it is. But the server built those copies one at a time, for every catalog and every client: Power BI opens eight sessions at once, and the last one waited for all the others. Schemas are now built side by side; sessions that share a schema still build it once.
- **No stray catalog per Power BI session.** Power BI opens every session with an empty statement that names no catalog, and the server answered it by building the first catalog in `datasources.xml`, whichever catalog the report used. An empty statement naming no catalog now needs no catalog. A statement that names one, or a real query that names none, behaves as before.

## 2026.12.18

Server `10.0.123` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

OnTime sample setup only: the server, the modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Faster OnTime sample.** `clickhouse/init-scripts/ontime-star.sql` now gives `ontime_fact` two aggregate projections, `p_month_airline` (year, quarter, month, airline) and `p_month_airline_origin` (the same plus the origin airport), with the sums of the six measure columns. ClickHouse uses them by itself for the cube's queries by those levels, reading a few thousand pre-summed rows instead of the whole fact table; the answers are the same. On the full 182 million rows a typical query went from about half a second to under 20 ms. They are created with the table, so they apply when the star tables are next built. An existing installation can add them without a rebuild:

  ```sql
  ALTER TABLE default.ontime_fact ADD PROJECTION p_month_airline (
    SELECT Year, Quarter, QuarterName, Month, MonthName, Reporting_Airline,
           sum(Flights) AS Flights, sum(Cancelled) AS Cancelled, sum(Diverted) AS Diverted, sum(ArrDel15) AS ArrDel15,
           sum(ArrDelayMinutes) AS ArrDelayMinutes, sum(DepDelayMinutes) AS DepDelayMinutes, count() AS n
    GROUP BY Year, Quarter, QuarterName, Month, MonthName, Reporting_Airline);
  ALTER TABLE default.ontime_fact ADD PROJECTION p_month_airline_origin (
    SELECT Year, Quarter, QuarterName, Month, MonthName, Reporting_Airline, OriginStateName, OriginCityName, OriginCode,
           sum(Flights) AS Flights, sum(Cancelled) AS Cancelled, sum(Diverted) AS Diverted, sum(ArrDel15) AS ArrDel15,
           sum(ArrDelayMinutes) AS ArrDelayMinutes, sum(DepDelayMinutes) AS DepDelayMinutes, count() AS n
    GROUP BY Year, Quarter, QuarterName, Month, MonthName, Reporting_Airline, OriginStateName, OriginCityName, OriginCode);
  ALTER TABLE default.ontime_fact MATERIALIZE PROJECTION p_month_airline SETTINGS mutations_sync = 1;
  ALTER TABLE default.ontime_fact MATERIALIZE PROJECTION p_month_airline_origin SETTINGS mutations_sync = 1;
  ```

## 2026.12.17.5

Server `10.0.123` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.123` (was `10.0.122`, engine `9.3.0-emondrian.120`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Faster `NonEmptyCrossJoin` inside calculated measures.** When a calculated measure in the query refers to a hierarchy the crossjoin iterates (for example through `Ancestor(<hierarchy>.CurrentMember, ...)`, as Power BI's time filters write it), the server evaluates the crossjoin itself instead of in SQL and tests each tuple with that hierarchy at its All member. Every tuple that differs only on such hierarchies was tested separately in the same context, reading the same cells, for every cell of the query. The test is now done once per distinct combination of the remaining members. The tuples kept and the answers are unchanged.

## 2026.12.17.4

Server `10.0.122` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.122` (was `10.0.121`, engine `9.3.0-emondrian.119`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **No slow second run for filtered queries in a new session.** Power BI sends a report's filters as subselects. Cells read from the database under a subselect were cached in a form the next query's lookups did not recognise, so the second time a session ran a filtered visual it found nothing in the cache and evaluated the whole query once more (without new SQL); only the third run was fast. Power BI opens new sessions on every refresh and when a report is opened, so this cost showed up often. The second run is now as fast as later ones. Answers are unchanged.

## 2026.12.17.3

Server `10.0.121` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.121` (was `10.0.120`, engine `9.3.0-emondrian.118`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **`StrToMember` resolves a name once per query.** A calculated measure that builds a member name and converts it with `StrToMember` looked the name up again for every cell. The lookup is now kept for the rest of the query; a name that matches no member still fails each time, as before.
- **Faster native reads with calculated measures on a virtual cube.** Choosing which base cubes a native read joins walked every calculated measure's formula again for every crossjoin; the server now does that once per formula. A measure of the same name with a different formula in a later query is walked again.
- **Less overhead in the cancellation check.** The check that runs during a query read the JVM's memory use each time; it now does so at most every 100 ms, and not at all when no memory limit is set.

## 2026.12.17.2

Server `10.0.120` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

The authentication gateway only: run `git pull` and `docker compose up -d --build --remove-orphans` (or `./setup.sh`), which rebuilds the gateway. The server, the modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **No personal token in the gateway's error log.** nginx adds the request line to every error-log line written during a request, so with a personal token in the server address (`/xmla?emondrian_token=…`), the gateway's own messages and nginx's "request body is buffered to a temporary file" warning wrote the token in plain text. The gateway now writes its messages without the request line, and keeps request bodies up to 1 MB in memory, which also ends the temporary-file warning for nearly every Power BI request. The access log already masked the token. If you ship the gateway's logs anywhere, consider tokens seen in them exposed and issue new ones.

## 2026.12.17.1

Server `10.0.120` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.120` (was `10.0.119`, engine `9.3.0-emondrian.117`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Faster queries with many nested calculated measures.** Before reading a crossjoin from the database, the server checks which members the query's calculated measures refer to. It walked every measure's formula again, nested measures once for each time they were named, for every crossjoin of every cell; it now does that once per formula.
- **`<Level>.Members` built once per query** when it cannot depend on the cell (outside NON EMPTY), instead of once per row: a calculated measure such as `Tail(EXISTING [Date].[Month].Members, 1)` read for each row of a table rebuilt the whole member list each time. Answers are unchanged.

## 2026.12.17

Server `10.0.119` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.119` (was `10.0.118`, engine `9.3.0-emondrian.116`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Faster Power BI table visuals with many calculated columns.** Two costs that grew with the query rather than with the data: every cell lookup under nested subselects rebuilt the subselects' conditions as text for its cache key, and `EXISTING` compared each member with every hierarchy of the cube. Both are now done once. Answers are unchanged.

## 2026.12.16.6

Server `10.0.118` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

The authentication gateway only: run `git pull` and `docker compose up -d --build --remove-orphans` (or `./setup.sh`), which rebuilds the gateway and its configuration step. The server, the modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Power BI Service with each report viewer's own rights.** A live report in Power BI Service runs through the Power BI gateway, which connects with its own account and names the viewer (signed in by Microsoft Entra ID) in the XML/A property `EffectiveUserName`. With `power_bi_gateway` in `auth/identity.yml` (the gateway's accounts and its machines' addresses), the authentication gateway looks the viewer up in Keycloak by user name or e-mail and runs the query with the viewer's user name and groups, so server rights and row-level security are the viewer's. eMondrian needs no connection to Entra ID. `EffectiveUserName` from any other account or address is refused, and so is an unknown or disabled viewer; `create_viewers: true` creates the account of a viewer Keycloak does not know yet, with no groups. `default_groups` gives the groups of a user in no group at all. Off unless configured. Set-up with a user name and password (HTTP Basic): `auth/README.md`, "Power BI Service: each report viewer's own rights".

## 2026.12.16.5

Server `10.0.118` · modules `0.0.0.141` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.118` (was `10.0.117`, engine `9.3.0-emondrian.115`) and modules `0.0.0.141` (was `0.0.0.140`): run `git pull`, `docker compose pull` and `docker compose up -d`. The web tools, the Dashboard, Chat and the entry page are unchanged.

- **Filters on an attribute with empty values no longer join.** With `nullMember="true"` (2026.12.16.4), a filter on such an attribute — a slicer on its `#null` member, or a Power BI table cross-filter mixing empty and filled values — still joined the dimension table. It now reads the fact table's copy as well, and the server keeps out the rows without a dimension row once for the whole statement, as the join did. The cube authoring guide says so.

## 2026.12.16.4

Server `10.0.117` · modules `0.0.0.140` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.117` (was `10.0.116`, engine `9.3.0-emondrian.114`) and modules `0.0.0.140` (was `0.0.0.139`): run `git pull`, `docker compose pull` and `docker compose up -d`. The web tools, the Dashboard, Chat and the entry page are unchanged.

- **An attribute with empty values can be mapped too.** An attribute whose dimension has rows without a value (a `#null` member, such as a contract that has no end date) could not get an `<AttributeMapping>`: mapped, its `#null` member also collected the fact rows that had no dimension row at all. With `nullMember="true"` the empty value is the `#null` member, and the server keeps those other rows out, so the numbers stay those of the join.
- **Member properties come from the fact table as well.** A level's properties that are mapped attributes are now read from the fact table, where one such property used to bring the join to the dimension back. In the trial that asked for this, these were the last joins left, about 15% of the database time.
- **The cube authoring guide** explains both, and tells AI agents to lead a fact table's sort order with a low-cardinality column every report filters on.

## 2026.12.16.3

Server `10.0.116` · modules `0.0.0.139` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Modules `0.0.0.139` (was `0.0.0.138`): run `git pull` and `docker compose restart`, which loads the new modules. Everything else is unchanged.

- **AI agents map fact columns the way that pays off.** The cube authoring guide's section on `<AttributeMapping>` now says what a mapping covers since server `10.0.115`/`10.0.116` (member reads and filters, not only cell values) and `factNameColumn`. It also says which attributes must stay unmapped (those with a real `#null` member). And it tells agents to map a key attribute to the fact table's own foreign key rather than a copy: a copy loses the table's sort order, and a client's trial read 3.7 times as many rows that way. It adds the recipe behind 2026.12.16.2's faster OnTime, with its numbers.

## 2026.12.16.2

Server `10.0.116` · modules `0.0.0.138` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

The OnTime sample changes: run `git pull` and `docker compose up -d`. The next `ontime-init` run builds the new tables from the data already loaded. The server, the modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **The OnTime catalog is about three times faster on the full data.** Its dimensions were views that grouped the whole flights table on every read. They are now small tables, and a new table, `ontime_fact`, holds a copy of every key and name the members are made of. `ontime-init` builds them after each load (`clickhouse/init-scripts/ontime-star.sql`, filled one year at a time so a server with little memory can build them), and `schema/OnTime.xml` reads them with an `<AttributeMapping>` per attribute. On demo.emondrian.com's full data (182 million flights) its logged queries took 44 s instead of 138 s.
- **Six airports are no longer counted twice.** SJU, GUM, SPN, STT, STX and Concord (`USA`) appear in the data under two city or state spellings. The old views kept both, so their flights were counted under each, including under a state with no name. Each airport now has one spelling, its most frequent, and the totals by state, city and airport match the flights.

## 2026.12.16.1

Server `10.0.116` · modules `0.0.0.138` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.116` (was `10.0.115`, engine `9.3.0-emondrian.113`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Mappings on a shared dimension now apply.** An `<AttributeMapping>` placed on a `<DimensionUsage>` was ignored for the attributes of a shared dimension, so every query on them still joined the dimension table. They now read the fact table's column, as mappings on a cube's own `<Dimension>` already did, and `factNameColumn` works there too.
- **The schema check knows `factNameColumn`** and no longer warns about it as an unknown attribute.

## 2026.12.16

Server `10.0.115` · modules `0.0.0.138` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.115` (was `10.0.114`, engine `9.3.0-emondrian.112`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **A fact table that carries its dimensions' columns is read without joins.** An `<AttributeMapping>` already let cell values come from a column of the fact table instead of a join to the dimension table. Now the members do too: a query that lists the members with data (`NON EMPTY`, `TopCount`, `Order`, `Filter`, `Descendants`), and a filter sent as a subselect (Power BI's slicers, Dashboard filters with several members), read the fact table alone when every attribute it touches is mapped. The new `factNameColumn` maps an attribute's name column the same way. Plain member lists still read the dimension table, which can now be a small table instead of a view over the whole fact table.
- **What a mapping now promises.** Every value in a mapped fact column must be a key of the dimension table; an empty (NULL) value means the row has no member, as a join would drop it. Schemas without `<AttributeMapping>` are unaffected.

## 2026.12.15.2

Server `10.0.114` · modules `0.0.0.138` · OLAP Client `1.2.3` · Dashboard `0.3.2` · Chat `0.1.0` · entry `1.6.0`

Dashboard `0.3.2` (was `0.3.1`): run `git pull`, `docker compose pull dashboard` and `docker compose up -d dashboard`. Everything else is unchanged.

- **Dashboards choose items by their meaning.** The dashboard authoring guide sends an AI agent to `describe_cube` and has it choose measures and levels by the descriptions 2026.12.15.1 brought, asking the person where neither the descriptions nor the names settle it.
- **A comparison with the previous period no longer breaks when several periods are selected.** Several selected members of a filter become one aggregate, and a Dataset that stepped from it to the period before (PrevMember, Lag) failed, so every widget on it said "The query failed". A filter can now allow one member only, saving warns when a Dataset fails with several members selected, and the authoring guide shows how to compare from the selection instead.
- **"Filtered by" names the selection.** With several members selected, a pivot showed an internal name such as `__filter_year`; it now shows `Year: 2025, 2026`.

## 2026.12.15.1

Server `10.0.114` · modules `0.0.0.138` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Modules `0.0.0.138` (was `0.0.0.137`): run `git pull` and `docker compose restart eMondrian`. The server, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Agents describe what they model.** The cube authoring guide asks an AI agent that writes a schema to give every cube, dimension, attribute, measure and calculated member a description of what it means: what it counts and in which unit, how it adds up, the other names people use for it, and when another item is the right one. Where the meaning is unclear, the agent asks instead of guessing.
- **Agents find items by their meaning.** `describe_cube` now shows each item's description, so an agent building a query or a dashboard later can pick the measure or attribute that answers the question, not only one whose name looks right.

## 2026.12.14.1

Server `10.0.114` · modules `0.0.0.137` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Modules `0.0.0.137` (was `0.0.0.136`): run `git pull` and `docker compose restart eMondrian`. The server, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **AI agents can work with Dashboard Themes.** An agent connected to eMondrian's MCP can list, read, create, change and delete Themes (the shared looks of Dashboard 0.3), give other people rights on a Theme, and, as an administrator, choose the default Theme. A change of rights on a Theme and a change of the default Theme are written to the MCP log like a change of rights on a dashboard.
- **Hard-to-read colours are reported.** When a dashboard or a Theme is saved with colours that are hard to read, the agent tells the person which colours and offers a fix. The dashboard or Theme is saved either way.

## 2026.12.13.1

Server `10.0.114` · modules `0.0.0.136` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Modules `0.0.0.136` (was `0.0.0.135`): run `git pull` and `docker compose restart eMondrian`. The server, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Power BI: clicking a data point with a two-column category no longer breaks the page.** When the clicked bar or point stood for two columns at once (a year and a month, an age range and a gender), Power BI's highlight query filtered on both columns together, and every other visual on the page showed "Error fetching data for this visual". That filter is now supported, and the other visuals highlight the clicked combination as they do for a one-column category.

## 2026.12.12.4

Server `10.0.114` · modules `0.0.0.135` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.114` (was `10.0.113`, engine `9.3.0-emondrian.111`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Faster connections from Power BI and Excel.** A request for the server's properties or data sources that named no catalog loaded the first catalog's schema in full, once for every new connection. These requests are now answered from `datasources.xml` without loading any schema. Requests that name a catalog work as before.

## 2026.12.12.3

Server `10.0.113` · modules `0.0.0.135` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.113` (was `10.0.112`, engine `9.3.0-emondrian.110`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Faster visuals on virtual cubes.** To find which rows of two or more columns have data (for example Year × Month), the server read the fact table of every cube in a virtual cube, whatever measures the visual showed. It now reads only the fact tables of the cubes whose measures the query uses.

## 2026.12.12.2

Server `10.0.112` · modules `0.0.0.135` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.112` (was `10.0.111`, engine `9.3.0-emondrian.109`) and modules: run `git pull`, `docker compose pull` and `docker compose up -d`. The web tools, the Dashboard, Chat and the entry page are unchanged.

- **A filter on no measure lost rows when the cube has aggregate tables.** `FILTER(VALUES('Time'[Year]), TRUE())` or a condition such as `1 = 1` returned only the years with data when aggregate tables were in use. It now returns every year.
- **Faster `GENERATE` queries with a filter on the same dimension.** When a `GENERATE` over pairs of columns was filtered on an attribute of one of those columns' dimensions, the pairs were read member by member instead of in one SQL query. They are now read in one query.

## 2026.12.12.1

Server `10.0.111` · modules `0.0.0.134` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.111` (was `10.0.110`, engine `9.3.0-emondrian.108`) and modules: run `git pull`, `docker compose pull` and `docker compose up -d`. The web tools, the Dashboard, Chat and the entry page are unchanged.

- **"Is blank" filters missed the rows without data.** A filter that keeps rows where a measure is blank, such as Power BI's "is blank" filter or `FILTER(VALUES('Time'[Year]), ISBLANK([Sales]))`, returned none of the rows without data, for example a year without sales. The same happened with `ISBLANK(...) || ...`, `IsEmpty(...)` and `NOT ([m] > x)` in MDX. Such filters now return those rows.
- **`TRUE()` and `FALSE()` in `||`, `&&`, `OR`, `AND` and `NOT`.** `ISBLANK([Sales]) || FALSE()` failed with "No function matches signature"; it now works.

## 2026.12.12

Server `10.0.110` · modules `0.0.0.133` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.110` (was `10.0.109`, engine `9.3.0-emondrian.107`) and modules: run `git pull`, `docker compose pull` and `docker compose up -d`. The web tools, the Dashboard, Chat and the entry page are unchanged.

- **Faster row filters with OR and AND.** In a filter such as "has a value last year, or a status check passes", the second condition was evaluated on every row even when the first one had already decided it. Once the data is in the cache, the server now stops at the first condition that decides. A table whose rows are filtered this way can be several times faster.
- **DAX `NOT` without parentheses.** `NOT ISBLANK([Sales])` is accepted, as in Power BI; before, only `NOT(ISBLANK([Sales]))` was. As in DAX, `NOT` applies to the whole comparison after it.

## 2026.12.11.9

Server `10.0.109` · modules `0.0.0.132` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.109` (was `10.0.108`, engine `9.3.0-emondrian.106`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard, Chat and the entry page are unchanged.

- **Error on a Power BI table total on a virtual cube.** When a page filter left one member in a total that combines two columns (for example one city), the query failed with a server error instead of returning the total. It now returns the same value as without the filter shortcut.

## 2026.12.11.8

Server `10.0.108` · modules `0.0.0.132` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Server `10.0.108` (was `10.0.107`, engine `9.3.0-emondrian.105`) and modules: run `git pull`, `docker compose pull` and `docker compose up -d`. The web tools, the Dashboard, Chat and the entry page are unchanged.

- **Wrong results after a filter on another attribute with the same value.** Two Power BI filters on different attributes of one dimension that both select the same value (for example "contract ended in earlier years" = Yes and "contract ends this year" = Yes) were taken for the same filter by the server's caches. The second report then showed the first one's rows and totals, often none at all, and not only in the same session. Each filter is now told apart by its column.
- **Faster Power BI tables with a "not blank" row filter on a virtual cube.** In 2026.12.11.5, when the measures' cubes do not join every filtered dimension, the combinations were still all checked one by one. Where those cubes join every column of the table, only the combinations with data are now read, in one statement.

## 2026.12.11.7

Server `10.0.107` · modules `0.0.0.131` · OLAP Client `1.2.3` · Dashboard `0.3.1` · Chat `0.1.0` · entry `1.6.0`

Run the upgrade above. Chat stays off unless you turn it on.

- **eMondrian Chat (new, opt-in).** An AI assistant at `/chat/`: people ask in plain words, and it describes cubes, runs queries and builds or changes dashboards through the MCP server, as the signed-in person. Query results go to the agent and to the Claude API under your own key; result cards show the numbers straight from the server. Turn it on with `ENABLE_SERVICE_CHAT=true` and `ANTHROPIC_API_KEY` in `.env` and `docker compose --profile chat up -d`; it needs a licence key including `CHAT`. With authentication on, the gateway streams its replies without buffering.
- **Dashboard 0.3.1: Styles and Themes.** A dashboard has a Style (colours, fonts, palette, buttons and fields), set by the agent or in the dashboard menu, and can use a shared Theme from the new Themes page; a colour can be fixed to a member in a chart. Every save measures readability in the light and dark looks and warns about colours that are hard to read. With Chat on, **Edit with AI** opens it beside a dashboard and **Ask AI** on the list.
- **Entry 1.6.0.** The main page links to Chat next to the Dashboard. The Copy buttons work over plain `http` too; before, they only selected the text.

## 2026.12.11.6

Server `10.0.107` · modules `0.0.0.131` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules only: run `git pull` and `docker compose restart eMondrian`. Everything else is unchanged.

- **2026.12.11.5's memory release now works for SSE clients too.** An MCP client connected through `/mcp/sse` that disconnected still kept its schema copies until the hourly cleanup; they are now freed within about a minute. Clients on the streamable `/mcp` endpoint were not affected.

## 2026.12.11.5

Server `10.0.107` · modules `0.0.0.130` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules only: run `git pull` and `docker compose restart eMondrian`. Everything else is unchanged.

- **MCP sessions free their memory when they end.** Each MCP session keeps its own copy of the schemas it opened. Until now those copies were freed only after an hour without activity, so an agent or script that opened a new MCP session for every call could fill the server's memory. They are now freed as soon as the client disconnects. To notice a client that went away without saying so, the server sends an MCP `ping` on each open SSE stream once a minute.
- **Faster Power BI tables with a "not blank" row filter, when the schema says how.** A table such as employers × brokers that keeps only the rows where some measures are not blank used to read those measures for every combination. If each of them is a stored measure, or a calculated measure that declares `NON_EMPTY_BEHAVIOR` (the SSAS property naming the stored measures it is blank without, `<CalculatedMemberProperty name="NON_EMPTY_BEHAVIOR" value="[Measures].[Contracts]"/>`), the combinations are first narrowed to those with data. The declaration is a promise about your measure; a wrong one hides rows. Without it nothing changes.

## 2026.12.11.4

Server `10.0.107` · modules `0.0.0.129` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules only: run `git pull` and `docker compose restart eMondrian`. Everything else is unchanged.

- **2026.12.11.3's speed-up now reaches every query shape.** A page filter on one dimension of a Power BI table narrows that dimension before the rows are paired and the measures are read, also where the table's first columns are two attributes of one dimension (for example employer and contract end) and in the queries Power BI sends for totals.

## 2026.12.11.3

Server `10.0.107` · modules `0.0.0.128` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules only: run `git pull` and `docker compose restart eMondrian`. Everything else is unchanged.

- **Faster Power BI tables of two dimensions under a page filter on one of them.** A table such as employers × brokers, filtered to one employer, built every employer × broker pair before applying the filter; the filter now narrows the employers first.

## 2026.12.11.2

Server `10.0.107` · modules `0.0.0.127` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules only: run `git pull` and `docker compose restart eMondrian`. Everything else is unchanged.

- **Line charts with a legend could be empty in 2026.12.11.1.** When the legend values were limited to the first N (Desktop's line charts do this), the legend filter was still checked without the axis value, and a measure that is blank there emptied the chart. Each axis value now takes its legend values from the pairs that have data.
- **"Top N" visual filters under a page filter on the same column.** A visual filter such as "top 14 months by a measure" on a page filtered to one month returned nothing: the top 14 were picked from all months and the page's month was not among them. The page filter now applies first, as in Power BI.
- **Tables with a legend-style row filter and a "top N" visual filter were slow in 2026.12.11.1.** The measures were read for every row before the top N rows were applied; the top N now restrict the rows first.

## 2026.12.11.1

Server `10.0.107` · modules `0.0.0.126` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules only: run `git pull` and `docker compose restart eMondrian`. Everything else is unchanged.

- **Power BI chart legends lost series.** For a chart with a legend, Power BI asks which legend values have data on each axis value. The server checked the legend values once without the axis value, and in Desktop's exact query it dropped the axis part as well, so a measure that means something else without that context (for example "no year selected: the current month") left legend entries and their series out. Each pair is now checked in its own context.

## 2026.12.11

Server `10.0.107` · modules `0.0.0.125` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.107` (was `10.0.106`, engine unchanged) and modules `0.0.0.125`: run `git pull`, `docker compose pull` and `docker compose up -d`. The web tools, the Dashboard and the entry page are unchanged.

- **The server no longer hangs when it runs out of memory.** The image set no heap size, so Java took a quarter of the host's memory, and when it ran out the server stayed up but answered no query until it was restarted by hand. The server now uses 70% of the container's memory limit (or of the host's, without one), exits on its first out-of-memory error so that Docker restarts it, and leaves one heap dump (`java_pid<N>.hprof`, the size of the heap) in `logs/`; read it or delete it, since a second one is not written while it is there. An `-Xmx` in `JAVA_TOOL_OPTIONS` still overrides the percentage; on a shared host, give the `eMondrian` service a memory limit instead.
- **Large MCP answers cost the traffic log little memory.** The MCP traffic log copied and parsed every answer whole to log a few fields, which with answers of several megabytes (`execute_query` with many rows) was where the memory ran out. It now keeps at most 1M characters of an answer and logs a larger one by its request id, method and size; in `full` mode its result is logged as too large.

## 2026.12.10.3

Server `10.0.106` · modules `0.0.0.124` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.106` (was `10.0.105`, engine `9.3.0-emondrian.104`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard and the entry page are unchanged.

- **Power BI total rows over large tables.** A table's total row is computed over the table's rows, the ones with a value (`NOT ISBLANK`). For an average or a distinct count the server listed those rows in the SQL one by one, so a total over a few thousand rows became a statement of half a megabyte that ClickHouse refused ("Max query size exceeded"), or that a database with a limit refused above 1,000 rows. Such a filter is now written as one subquery on the table, whatever the number of rows. It applies from 100 rows on; `-Dmondrian.rolap.tupleSubqueryMinTuples=0` turns it off.
- **Total rows over a virtual cube with measures from several base cubes** could join a dimension to the wrong fact table, with no join between the two facts: a result multiplied out until the database ran out of memory. Each base cube now gets its own filter.

## 2026.12.10.2

Server `10.0.105` · modules `0.0.0.124` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules only: run `git pull` and `docker compose restart eMondrian`. Everything else is unchanged.

- **2026.12.10.1 withdrawn.** Its fix for Power BI tables with a value filter on a measure gave the right rows but, on a table of about 1,700 companies × brokers, took about 19 minutes on the server where the previous release answered in seconds. This release compiles those queries as 2026.12.10 did; such a table is again empty until a faster fix is ready. If you updated to 2026.12.10.1, update to this one.

## 2026.12.10.1

Server `10.0.105` · modules `0.0.0.123` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules only: run `git pull` and `docker compose restart eMondrian` (the server reads the modules at its start). The server image, the web tools, the Dashboard and the entry page are unchanged.

- **Power BI tables with a value filter on a measure** returned no rows when the table had columns from two dimensions, for example companies and brokers with the visual filter "registrations is 0 or blank". The filter read the measure for each broker over all companies instead of for each company and broker. It is now read per row. A filter that only hides blank rows (the default) is unaffected.

## 2026.12.10

Server `10.0.105` · modules `0.0.0.122` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.105` (was `10.0.104`, engine `9.3.0-emondrian.103`), modules `0.0.0.122` and the authentication gateway: run `git pull`, `docker compose pull` and `docker compose up -d --build` (the `--build` matters: the gateway is built from this repository). The web tools, the Dashboard and the entry page are unchanged.

- **Hierarchy slicers in Power BI.** Desktop showed every hierarchy slicer (Year > Quarter > Month) as "connected to an old version of Analysis Services". It offers them only when the model declares the `SummarizeColumns` capability, which it now does; the reported server version is unchanged. A selection in such a slicer is now also applied to the values of a matrix that has one of its levels on an axis: before, the column showed the whole quarter and the total every year.
- **Faster pages with a slicer.** One value chosen in a slicer was re-evaluated in every cell, scanning all members of its column each time (seconds of server time on a chart with thousands of points); it is now evaluated once per query.
- **Less SQL for `NON EMPTY`.** A `NON EMPTY` axis is checked against the measures shown beside it, not also against the stored measures a calculated measure reads. Those were loaded for every period although no cell needed them, and could keep a row that is empty for the measures shown.
- **Filters on the fact table's key.** A filter on the level a dimension is joined on (a month key, say) is written on the fact table's own column, the join kept, so databases such as ClickHouse use the fact table's primary key.
- **`MEDIANX`** in DAX, used by Power BI's median reference line.
- **Field names that differ only by `#`, `%` or case** (`# Orders` and `% Orders`) no longer stop Power BI from loading the model.
- **No more 502 after an update.** The gateway looked up the entry container's address once, at its start. When `docker compose up -d` recreated the entry container (as after `git pull` to 2026.12.09) and left the gateway running, every page and `/xmla` answered 502 until `docker compose restart auth_gateway`. It now looks the address up again every 10 seconds, as it already did for Keycloak.

## 2026.12.09

Server `10.0.104` · modules `0.0.0.121` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Setup and the compose file only (run `git pull` and `docker compose up -d`). The server image, the modules, the web tools, the Dashboard and the entry page are unchanged.

- **The server starts without the OnTime sample data.** The BTS site the sample comes from (`transtats.bts.gov`) currently resets connections. Setup stopped there, and even a manual `docker compose up -d` left the server, the entry page and the gateway in *Created*, because they waited for the OnTime load to succeed. Now nothing waits for it: a failed download is a warning, the OnTime catalog stays empty until it is loaded, and FoodMart is not affected.
- **`./setup.sh --skip-ontime`** (Windows: `-SkipOnTime`, or `SKIP_ONTIME=1`) skips the sample on purpose. Load it later with `./clickhouse/scripts/setup-ontime.sh --sample && docker compose up ontime-init`.
- **A re-run of setup no longer needs the BTS site** when the sample file is already downloaded, and `ONTIME_BASE_URL` points the download at a copy of the BTS files elsewhere.
- **README:** the memory the stack needs (about 4 GB for the containers, 8 GB host comfortable), and that Quick Start starts the whole stack, with the authentication gateway and Keycloak.

## 2026.12.08

Server `10.0.104` · modules `0.0.0.121` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.104` (was `10.0.103`, engine `9.3.0-emondrian.102`): run `git pull`, `docker compose pull` and `docker compose up -d`. The modules, the web tools, the Dashboard and the entry page are unchanged.

- **Visual totals work with calculated measures.** Expanding a hierarchy with visual totals on, with a calculated measure such as a ratio (FoodMart Warehouse's `Average Warehouse Sale`), failed with "Could not find an aggregator in the current evaluation context". A visual total of a calculated measure is now computed from the totals of the members shown under it: a ratio is the ratio of their totals, as in Analysis Services.

## 2026.11.25.1

Server `10.0.103` · modules `0.0.0.121` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

The authentication gateway only (run `git pull` and `docker compose up -d --build`). The server image, the modules, the web tools, the Dashboard and the entry page are unchanged.

- **With HTTPS on, an `http://` address works for Excel, Power BI and MCP clients too.** The plain-HTTP port redirected with `301`, which clients may follow by sending a POST again as a GET without its body; XML/A and MCP requests are POSTs, so they failed. It now redirects with `308`, which keeps the method and the body. Still give clients the `https://` address: a request sent to `http://` crosses the network unencrypted before it is redirected.

## 2026.11.25

Server `10.0.103` · modules `0.0.0.121` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules `0.0.0.121` (were `0.0.0.120`): run `git pull` and `docker compose restart eMondrian`. The server image, the web tools, the Dashboard, the entry page and `docker-compose.yml` are unchanged.

- **Currency measures keep their format in Excel.** `make_excel_pivot` now gives a measure formatted `Currency` Excel's currency format, shown in the reader's own currency, where it used to fall back to General.
- **DRILLTHROUGH through MCP gives a clear answer.** `execute_query` runs SELECT queries; a DRILLTHROUGH statement used to fail with an internal error and is now refused with a message that points to `/xmla` (Excel's Show Details) instead.
- **Clearer answers for an agent on a catalog that is synthetic-only for agents.** A refusal for a missing right names the user and the right again (it showed `'?'`), `list_catalogs` names the `(synthetic)` copy only when it exists, and the refusal no longer promises the structure tools: it says which right each of them needs.

## 2026.11.24.4

Server `10.0.103` · modules `0.0.0.120` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules `0.0.0.120` (were `0.0.0.119`): run `git pull` and `docker compose restart eMondrian`. The server image, the web tools, the Dashboard, the entry page and `docker-compose.yml` are unchanged.

- **An AI agent can make an Excel workbook for a cube.** The new MCP tool `make_excel_pivot` writes an `.xlsx` with a PivotTable connected live to the server, laid out with the measures, rows, columns and filters the agent chooses, and returns it for the agent to save. The workbook holds no data and no password: Excel reads the numbers from the server when the file is opened and refreshed, under the reader's own sign-in, so roles still decide what each reader sees. It needs no licence key. Give it the server's XML/A address as Excel will reach it (`dataSource`), unless the server sets one (`emondrian.mcp.publicXmlaUrl`).

## 2026.11.24.3

Server `10.0.103` · modules `0.0.0.119` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.103` (was `10.0.102`, engine `9.3.0-emondrian.101`) and modules `0.0.0.119` (were `0.0.0.118`): a manager's own figures in Power BI (run `git pull`, `docker compose pull` and `docker compose up -d`). The web tools, the Dashboard and the entry page are unchanged.

- **A manager's own figures in Power BI's parent-child matrix.** In a parent-child hierarchy such as an organisation chart, a manager can have figures of their own besides their team's. Power BI shows the hierarchy as Level 01, Level 02, …; a manager's own figures now appear as one more row under the manager, with the manager's name, as in Analysis Services. A total after "Expand all" now includes them: in FoodMart HR it is 39,431.67 and 616 employees, as before expanding, where it was 38,567.67 and 615.
- **A data member shows its manager's name.** In MDX, the data member of a parent-child member (`.DataMember`) was named by its key ("1"); it now has the member's name. `DataMember` of a data member is the member itself, as in Analysis Services.

## 2026.11.24.2

Server `10.0.102` · modules `0.0.0.118` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.102` (was `10.0.101`, engine `9.3.0-emondrian.100`) and modules `0.0.0.118` (were `0.0.0.117`, a version step only): the rest of the Top N fix of 2026.11.24.1 (run `git pull`, `docker compose pull` and `docker compose up -d`). The web tools, the Dashboard and the entry page are unchanged.

- **A Top N table's total under a page filter that keeps several members.** With a page filter keeping two states, a Top 3 cities table ranked its cities in the first state only, so its total left out the top cities of the other one (in FoodMart, Tacoma under a filter keeping CA and WA). Several selected members are now all taken into account.

## 2026.11.24.1

Server `10.0.101` · modules `0.0.0.117` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.101` (was `10.0.100`, engine `9.3.0-emondrian.99`) and modules `0.0.0.117` (were `0.0.0.116`): Power BI filters that act on the same column (run `git pull`, `docker compose pull` and `docker compose up -d`). The web tools, the Dashboard and the entry page are unchanged.

- **Two filters on the same column now combine.** In Power BI a table with a Top N filter, clicked on a row outside its top N, filters the other visuals by that row and by the Top N at once; nothing is in both, so they must be empty. The later filter used to replace the earlier one, and the other visuals showed numbers.
- **A Top N filter narrows the rows of its own table.** Under a Top 3 cities filter, a list of states shows the states of those three cities, not every state.
- **No more rows with only a caption.** When the filters left nothing, a visual could show a "(Blank)" bar or empty matrix rows. Such a result is now empty.
- **A Top N table's total under a page or report filter.** The total of a table with a Top N filter, on a page with a filter of its own, covered only some of its rows (one city of three). The Top N is now ranked within the page's filters, and the total covers all the rows shown.

## 2026.11.24

Server `10.0.100` · modules `0.0.0.116` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.100` (was `10.0.99`, engine `9.3.0-emondrian.98`) and modules `0.0.0.116` (were `0.0.0.115`): a Power BI matrix over a parent-child hierarchy (run `git pull`, `docker compose pull` and `docker compose up -d`). The web tools, the Dashboard and the entry page are unchanged.

- **Distinct counts over a parent-child hierarchy.** A member of a parent-child hierarchy, such as a manager in an organisation chart, stands for everybody under it. A distinct count over several such members (an MDX `Aggregate`, a set in `WHERE`, or the filter Power BI puts around a matrix total) counted the members themselves: a matrix over the Employees of FoodMart's HR cube showed 1 employee in its total instead of 616. It now counts the rows under them. Sums were right before and are unchanged.
- **A set of all of a manager's children is no longer read as the manager.** The manager has figures of their own besides the team's, so in FoodMart HR the children of Sheri Nowmer are 615 employees and Sheri Nowmer is 616.
- **Power BI's "Expand all" on a parent-child hierarchy shows each parent once.** Expanding one level showed the parent once per child, with that child's numbers. In FoodMart HR that was five "Sheri Nowmer" rows instead of one.

## 2026.11.23

Server `10.0.99` · modules `0.0.0.115` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Modules `0.0.0.115` (were `0.0.0.114`): run `git pull` and `docker compose restart eMondrian`. The server image, the web tools, the Dashboard, the entry page and `docker-compose.yml` are unchanged.

- **`execute_query` returns JSON on request.** The MCP tool takes `format`: `text` (the default, as before), `json`, a flat table of columns and rows, or `json-detailed`, which also gives each member's unique name and each value's formatted text. These are the same shapes as the REST API's. `maxRows` limits the rows returned (default 1,000, at most 10,000), and `truncated` says when rows were left out. A result with more than two axes cannot be a flat table and is refused.

## 2026.11.22.1

Server `10.0.99` · modules `0.0.0.114` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.99` (was `10.0.98`, engine `9.3.0-emondrian.97`): slicers in Excel (run `docker compose pull` and `docker compose up -d`). The modules, the web tools and the entry page are unchanged.

- **Slicers work on an OLAP pivot in Excel.** Excel asks the server how many members a slicer has and which of them have data, and could not read the whole numbers the server sent back (typed `xsd:integer`), so inserting a slicer failed. An MDX reply now types them `xsd:int`, as Analysis Services does. DAX replies are unchanged.

## 2026.11.21.2

Server `10.0.98` · modules `0.0.0.114` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.98` (was `10.0.97`, engine `9.3.0-emondrian.96`): captions in Excel (run `docker compose pull` and `docker compose up -d`). The modules, the web tools and the entry page are unchanged.

- **No more "#null" captions.** A member whose key is empty in the data (Store Size in SQFT for the stores with no size) is named `#null`, and Excel showed that name. Its caption is now blank; its name and unique name stay `#null`, so queries and reports that name it keep working.
- **A placeholder for a blank member carries its parent's caption.** In a ragged hierarchy shown to Excel, Vatican › Vatican › #null is now Vatican › Vatican › Vatican.

## 2026.11.21.1

Server `10.0.97` · modules `0.0.0.114` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.97` (was `10.0.96`, engine `9.3.0-emondrian.95`): ragged hierarchies in Excel (run `docker compose pull` and `docker compose up -d`). The modules, the web tools and the entry page are unchanged.

- **Ragged hierarchies expand in Excel PivotTables.** A hierarchy whose levels hide members (`hideMemberIf`, such as Store in the Sales Ragged cube, where Israel has no state) failed with error 0x800A03EC on every drill-down. Excel connects with *MDX Compatibility=1*, and as with Analysis Services the hidden members are now shown as placeholders under that setting (Israel › Israel › Haifa), so the hierarchy looks balanced. With *MDX Compatibility=2*, or a client that does not send the setting, they stay hidden as before.

## 2026.11.20.4

Server `10.0.96` · modules `0.0.0.114` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Server `10.0.96` (was `10.0.95`, engine `9.3.0-emondrian.94`): Excel PivotTables (run `docker compose pull` and `docker compose up -d`). The modules, the web tools and the entry page are unchanged.

- **Expanding a user hierarchy no longer repeats rows.** With Store expanded to the states, Excel showed USA twice; down to the store names, each city four times. The form Excel sends for each level, `DrilldownLevel(set, level, INCLUDE_CALC_MEMBERS)`, drilled every member again.
- **Label and value filters work in Excel PivotTables:** *Begins With*, *Contains*, *Greater Than* and the like. They were refused and Excel showed error 0x800A03EC. A filter is evaluated with the same user's roles, so a filtered total covers only what the user may see.
- **Top 10 works** (Value Filters > Top 10): the named sets Excel writes into that query were not found.
- **Cells carry their language** (`LANGUAGE`, the LCID of the connection's locale), as Analysis Services sends it with every cell.

## 2026.11.20.3

Server `10.0.95` · modules `0.0.0.114` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.5.0`

Entry page `1.5.0` (was `1.3.2`) and the authentication gateway (run `docker compose pull` and `docker compose up -d --build`). The server, the modules and the web tools are unchanged.

- **The main page shows the personal token itself.** With authentication on, *Power BI live connection* issues the signed-in user's token and shows the server address with it, once, with Copy; it asks before replacing a token, shows when the current one expires and was last used, revokes it, and links to `/account/tokens`. The gateway's own script (`/account/xmla-link.js`) now adds nothing to a page that has this section; it still adds one to an older entry page.
- **The main page says more about sign-in**: Excel and Power BI can use the token as the password, and an MCP agent acts as the user it signs in as. The logs section is hidden from users who may not read the logs.
- **The Dashboard comes first** among the tools on the main page, when it is turned on.

## 2026.11.20.2

Server `10.0.95` · modules `0.0.0.114` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.3.2`

Modules `0.0.0.114` (was `0.0.0.113`), the authentication gateway, its configuration step and the personal-token service (run `docker compose up -d --build`). **Incompatible changes: read the first four points before you upgrade.**

- **XML/A links (`eml_…`) stop working on the day you upgrade.** Every user now has one personal token, which does their work too: issue one on `/account/tokens` (or *Power BI live connection* on the main page), then change the server address of Power BI reports to `PUBLIC_URL/xmla?emondrian_token=<token>` and send new dashboard links, `PUBLIC_URL/dashboard/d/<id>?emondrian_token=<token>`. `xmla_links` in `auth/identity.yml` is ignored with a warning, and the token service drops its table of links at the first start.
- **One personal token per user.** Issuing one revokes the user's current one, wherever it is used. A user who has several when you upgrade keeps the newest; the others are revoked at the first start. `personal_tokens.max_per_user` is ignored with a warning. Give each consumer (a portal's backend, a client's links) a user of its own, so that revoking one stops nothing else.
- **The REST API takes a token in the `Authorization` header only.** `?emondrian_token=` on `/api/v1` now gets 401.
- **MCP:** `create_link`, `get_link` and `revoke_link` are removed; `create_token`, `list_tokens` and `revoke_token` replace them. `create_user` no longer takes `password` or `temporary_password`: the user chooses a password from an e-mail (`send_password_email`), or an administrator issues a token on `/account/tokens?user=<name>`.
- **Administrators issue tokens for users**: on `/account/tokens` (*For user*, or `?user=<name>&dashboard=<id>`, which shows the dashboard's link ready to copy) and with the tokens API, `POST /account/api/tokens` `{"user", "name", "days"}`, signed in with a password (Basic) or a sign-in's Bearer token; a personal token cannot issue or manage tokens. `GET` lists tokens (never their values) with who issued them; `DELETE` revokes. Not for another administrator unless `personal_tokens.issue_for_admins: true`.
- **No token passes through an AI agent** unless you allow it (`personal_tokens.issue_via_agents`, off by default): `create_token` then answers with the page an administrator opens in a browser, and an MCP client's OAuth token cannot issue tokens on the API. What this does not cover (an agent with a password and a shell, an agent driving an administrator's browser) is in `auth/README.md`, *Personal tokens*.
- **A dashboard link keeps the address's other parameters**: the gateway now removes only `emondrian_token` when it redirects.

## 2026.11.20.1

Server `10.0.95` · modules `0.0.0.113` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.3.2`

Modules `0.0.0.113` (was `0.0.0.112`), and the Dashboard's address in `docker-compose.auth.yml` (run `docker compose up -d`). The server and the web tools are unchanged.

- **Dashboard links include the port.** The links `create_dashboard`, `list_dashboards` and `get_dashboard` give, and the Dashboard's own, now start with `PUBLIC_URL`. On a server with a port other than 80 or 443 they lost the port before, so a link an agent gave didn't open as given.
- **MCP tools for roles.** An agent reads and changes one role at a time instead of rewriting the whole schema, whose file can be more than an MCP client takes back from one call: `list_roles` (each role's members and grants, and the schema's `defaultRole`), `get_role`, `save_role` (create or replace one role; the rest of the file stays as it is), `delete_role`, `set_default_role`, and `get_schema` with `part` (`outline`, `roles`, `cube:<name>`, `dimension:<name>`). `save_role` writes nothing unless the schema with the role is well-formed and loads in the engine; an unknown member is refused by name. The same rights as `save_schema`.
- **Check what a user sees before sharing.** With authentication on, a Keycloak administrator's agent can run `execute_query` and `describe_cube` with `as_user`: the user's groups and schema roles, so the agent sees exactly what that user will see. Logged in `logs/mcp-audit.log`.
- **The cube authoring guide has a section on roles** (`get_cube_authoring_guide`, section 19): rows with `rollupPolicy="partial"`, hiding measures, the `defaultRole` and the other catalogs, and the order for sharing a dashboard with a client.

## 2026.11.20

Server `10.0.95` · modules `0.0.0.112` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.3.2`

Modules `0.0.0.112` (was `0.0.0.111`), with the new REST module, and the authentication gateway and its configuration step (run `docker compose up -d --build`). The server and the web tools are unchanged.

- **REST API with JSON** at `/api/v1`, next to XML/A, for systems that are not BI clients (backends, scripts, ETL and low-code tools, services behind the gateway): `GET /api/v1/catalogs`, `GET /api/v1/catalogs/{catalog}/cubes/{cube}` (the model as the caller sees it) and `POST /api/v1/query` (MDX or DAX; the result as a flat table, plain values by default or captions, unique names and formatted values with `"format": "detailed"`). The same sign-in as XML/A (password, personal token, OAuth, an XML/A link, a trusted service with the gateway's secret), the caller's roles and row-level security on every query, a line per request in the gateway's access log. Read-only and free; limits on rows, cells, time and request size. OpenAPI at `/api/v1/openapi.json`; see *REST API (JSON)* in `auth/README.md`. New module `modules/emondrian-rest-0.0.0.112.jar`.
- **XML/A links also work on the REST API**, with the same expiry and revocation.
- **No CORS for other sites by default.** The gateway no longer passes on the `Access-Control-Allow-Origin: *` the entry page and the server sent on `/xmla` and `/api`, and refuses CORS pre-flights there: a web page on another site can no longer call them from a visitor's browser. If you have such a page, list its origin under `cors.allowed_origins` in `auth/identity.yml` and run `auth/scripts/apply-config.sh`. `CORS_ALLOW_ORIGIN` in `.env` no longer has an effect on these paths. MCP is unchanged. Run `docker compose up -d --build`.

## 2026.11.19

Server `10.0.95` · modules `0.0.0.111` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.3.2`

Modules `0.0.0.111` (was `0.0.0.110`), and the authentication gateway, its configuration step and the personal-token service (run `docker compose up -d --build`). The server and the web tools are unchanged.

- **Power BI live connection with authentication on: XML/A links.** Power BI Desktop's *Connect live* does not send a saved user name and password, so it could not connect to a server with authentication on (import mode and Excel could). A signed-in user now gets a personal address, `https://<server>/xmla?emondrian_token=…`, with **Get link** on the main page or on `/account/tokens`, and uses it as the server name. One link per user: a new one replaces the old. It expires after 30 days (`xmla_links` in `auth/identity.yml`), and an expired, replaced, revoked or altered link answers 401. The gateway removes the token before the request reaches eMondrian and masks it in its access log. See *XML/A links* in `auth/README.md`. Run `docker compose up -d --build` to rebuild the gateway and the token service.
- **The same link opens dashboards.** `https://<server>/dashboard/d/<id>?emondrian_token=…` opens a dashboard without signing in, as the link's user and with the Dashboard's own rights. The browser keeps the link in a cookie (at most 12 hours, never past the link's expiry), checked on every request: a replaced or revoked link, or a disabled user, ends it.
- **An administrator's agent can issue a link for a user** (MCP `create_link`, `get_link`, `revoke_link`, realm administrators only; modules `0.0.0.111`), so a user who has no password can open a dashboard or connect a client tool.
- **E-mail from Keycloak.** An `smtp:` section in `auth/identity.yml` (host, port, sender, `starttls`/`ssl`/`none`, user and password file) lets Keycloak send e-mails such as the set-password e-mail.

## 2026.11.18

Server `10.0.95` · modules `0.0.0.110` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.3.2`

Server `10.0.95` (was `10.0.94`). Everything else is unchanged.

- **A filter under row-level security gives the right answer.** For a user whose role sees only part of a hierarchy with `rollupPolicy="partial"` (for example only the state CA), a filter on a value the role hides or on a value that does not exist (`'Store'[Store.Store State] = "WA"` in DAX, a Power BI slicer or filter, or an MDX subselect) was ignored, and the user got their own total instead of an empty result. Nothing hidden was shown, but the number did not match the filter. Such a filter now gives an empty result; filters on values the role sees, and everything without a role, are unchanged.

## 2026.11.16.1

Server `10.0.94` · modules `0.0.0.110` · OLAP Client `1.2.3` · Dashboard `0.2.0` · entry `1.3.2`

Server `10.0.94` (was `10.0.92`), modules `0.0.0.110` (was `0.0.0.109`), Dashboard `0.2.0` (was `0.1.4`). The web tools are unchanged.

- **The levels Power Query names in a parent-child hierarchy work in MDX.** Power Query (Power BI import, Excel's "From Analysis Services") names the levels of a parent-child hierarchy `Level 01`, `Level 02`, … (for example FoodMart HR's `Employees`); the server now answers `[Employees].[Level 01].MEMBERS`, `.ALLMEMBERS` and `DESCENDANTS(…, [Employees].[Level 07], LEAVES)`, the queries Power Query sends to import such a table.
- **Dashboards have rights** (with authentication on). A new dashboard belongs to the person who created it: they and the dashboard administrators (`mondrian.security.dashboard.manage` in `auth/security/security.properties`, `/emondrian-admins` by default) may see, change and delete it and give other users, groups or everyone signed in the right to view or to edit it (**Share…** on the dashboard, or the MCP tool `set_dashboard_access`). The creator's and the administrators' own rights cannot be taken away. For someone without a right the dashboard does not exist: its link answers *not found*. Someone who may only view it cannot change it. Every change of rights made through MCP is written to `logs/mcp-audit.log`, whatever `emondrian.mcp.audit` says. Dashboards created before have no creator: the administrators own them and everyone signed in may view them. Without authentication nothing changes: everyone may use every dashboard.

  **Upgrading:** `./setup.sh` (Windows: `windows-setup.ps1`) adds `mondrian.security.dashboard.manage=/emondrian-admins` to your `auth/security/security.properties` once, when it has no such line, and prints it.
- **A Cancel from Excel or Power BI gets a normal answer.** It used to answer with the error "The query was canceled by user."; client cancels are now one line in `logs/mondrian.log` instead of an error with a stack trace.
- **Server rights are in one file, `auth/security/security.properties`**, the only place the server reads them from (`-Demondrian.security.file`). It is mounted read-only, so nothing reachable over the network can change it, the MCP tool `set_security` included, and an edit applies at the next request without a restart. Setup creates it from `auth/security/security.properties.example` and never overwrites it; git ignores it. `mondrian.security.*` lines in `auth/emondrian/mondrian.properties` and `-Dmondrian.security.*` options in `.env` are ignored from now on (the server log names any it finds).

  **Upgrading:** the first `./setup.sh` (Windows: `windows-setup.ps1`) after `git pull` moves your current rights from `auth/emondrian/mondrian.properties` into the new file and prints them. If you edited that file, `git pull` stops with *"Your local changes to the following files would be overwritten by merge: auth/emondrian/mondrian.properties"*. Then run:

  ```bash
  cp auth/emondrian/mondrian.properties auth/emondrian/mondrian.properties.mine
  git checkout auth/emondrian/mondrian.properties
  git pull
  ./setup.sh
  ```

  On Windows the same with `Copy-Item` for `cp` and `.\windows-setup.ps1`. Setup takes your rights from `mondrian.properties.mine`. Any other setting you changed in that file has to be copied back by hand.
- README, NOTICE and a new SECURITY.md: what each edition includes, which modules need a key, and how to report a vulnerability.

## 2026.11.16

Server `10.0.92` · modules `0.0.0.109` · OLAP Client `1.2.3` · Dashboard `0.1.4` · entry `1.3.2`

Modules `0.0.0.109` (were `0.0.0.108`). The server image, the web tools and the Dashboard are unchanged.

- **MCP tools no longer need a licence key.** A DAX query, `get_csdl` and the Power BI report tools still need a key including `DAX`, synthetic catalogs `SYNTHETIC`, dashboards `DASHBOARD`.

## 2026.11.15

Server `10.0.92` · modules `0.0.0.108` · OLAP Client `1.2.3` · Dashboard `0.1.4` · entry `1.3.2`

Groups by full path, a shorter token expiry tolerance, larger request headers and a secret between the gateway and eMondrian; server `10.0.92` (was `10.0.89`), modules `0.0.0.108` (were `0.0.0.106`) and Dashboard `0.1.4` (was `0.1.3`). The web tools are unchanged.

### Authentication

- **Groups are forwarded by their full path only,** top-level groups included: a member of `emondrian-admins` arrives as `/emondrian-admins`, a member of `WebAppUsers` inside `Sales` as `/Sales/WebAppUsers`. A group is never forwarded by its own name, so two groups of the same name under different parents are never taken for each other. Membership is not inherited: a right for `/Sales` does not reach the members of `/Sales/WebAppUsers`, and a member of a group inside `/emondrian-admins` is not an administrator. Groups of an external identity provider arrive under the source's name (`/entra/BI-Users`), so a provider can never grant a Keycloak or server group; plain names from Kerberos or a trusted proxy arrive as top-level paths (`Admins` as `/Admins`).
- **Server rights and schema roles name groups by path.** `auth/emondrian/mondrian.properties` now names `/emondrian-admins`, `/emondrian-editors` and `/emondrian-viewers`; write your own groups the same way, also in a schema's `<RoleMember name="/Sales/WebAppUsers"/>`.
- **Bearer tokens are refused at most 60 seconds after they expire** (was 120): `AUTH_TOKEN_LEEWAY` in `.env`, 0 to 300 seconds. A refusal now says why: `token expired` or `token not valid yet`.
- **Request headers up to 32 KB** (were 8 KB) at the gateway, the entry page and eMondrian, since every request carries the user's groups and access token.
- **Members of `emondrian-admins` are administrators of the realm in Keycloak.** Setup gives the group Keycloak's `realm-admin` role (it had no Keycloak role before, so the MCP tools for users, groups, the security file and switching authentication off refused everyone). It is Keycloak's full administration of the realm. Keycloak would pass it on to members of the group's subgroups, so while `emondrian-admins` has subgroups the role is not given (and taken back), apply logs an ERROR naming them, and the MCP tool `create_group` refuses to create one under it. See `auth/README.md`, *Users kept in Keycloak*.
- **Personal access tokens follow their owner.** At each use (checked at most every 30 seconds) the gateway asks Keycloak whether the owner still exists and is enabled, and forwards the owner's current groups, with a new service account `emondrian-gateway-lookup` that may only read users. Before, a token kept the groups it was issued with for its whole life (90 days by default), and disabling its owner did not stop it. While Keycloak cannot be reached, tokens not checked in the last 30 seconds are refused. The groups of an external identity provider come along, as of the user's last login through it.
- **A Basic login (Excel, Power BI) is reused at most until 30 seconds before its token expires** (5 minutes by default), however long `policy.basic_cache` is: disabling a user, changing a password or removing a group reaches Basic within one token lifetime (measured: 269 seconds).
- **eMondrian believes the forwarded user and groups only from the gateway.** The gateway sends a secret, `EMONDRIAN_FORWARDED_SECRET` in `.env`, with every request it forwards to eMondrian; a request that names a user without it is refused. Before, anything that reached eMondrian around the gateway (this machine, another container of the stack) could name itself an administrator. The Dashboard (`0.1.4`, `GATEWAY_ONLY`) answers only requests carrying the same secret; before, anything inside the stack could list, change and delete dashboards without logging in.
- **Pages behind the login are no longer kept by the browser.** The entry page, its scripts and data, the web tools, the logs and the Dashboard's answers are sent with `Cache-Control: no-store` (fonts, images and content-hashed scripts keep their own caching). Before, a browser could show the entry page from its cache after the session had ended, and the page's first request then opened the browser's own password dialog.
- **A page's own request never opens the browser's password dialog.** When a page's script (the entry page, the OLAP client) calls `/api` or `/xmla` after its session has ended, the answer is 401 without a Basic challenge: `{"error": "login_required", "login": "/"}` for a request that accepts JSON, a line of text otherwise. Excel, Power BI, scripts and `curl -u` still get the Basic challenge as before; the gateway tells the two apart by the browser's own `Sec-Fetch-Mode` header (or `X-Requested-With`).
- **Logging out ends the Keycloak session too.** `/logout` did not tell Keycloak which session to close, Keycloak refused the logout, and the next page logged the person straight back in. Sessions started before the upgrade log out properly after their next login.

### Server

- **`10.0.92`** (engine `9.3.0-emondrian.90`, was `.88`): Tomcat accepts 32 KB of request headers. With `-Demondrian.security.trustForwardedUser=true` the forwarded user and groups count only with the gateway's secret (`EMONDRIAN_FORWARDED_SECRET`); without the secret set, none are believed and the server logs an error at start. The engine reads server rights from a security file named with `-Dmondrian.security.file` and rereads it when it changes, and a long list filter such as Power BI's `TREATAS` over thousands of keys reaches the database as one `IN` list.

### Modules

- **MCP acts as the person calling.** Behind the gateway every MCP tool call uses the caller's user name and groups: the schema roles decide which data and which cubes they see, the server rights decide what they may change, and the traffic log names them. An MCP session over SSE belongs to the user who opened it. Before, every MCP call ran as the same anonymous identity.
- **`describe_cube`, `get_csdl` and `list_catalogs` need no server right**, like Excel's view of the model: the caller's roles limit what they show, the same as XML/A. `get_schema` (the schema file itself) still takes `schema.read`, and so do the formulas of calculated measures in `describe_cube`: without it they show as "(calculated)", as in Excel, which gets no formulas either.
- **DAX:** a filter on thousands of keys (`TREATAS`, `IN { … }`) no longer overflows; it reaches the database as one `IN` list.
- **DAX: numbers work on a numeric key's column.** `'Customer'[Customer.Customer Id] = 3`, `IN {1, 2, 3}`, `TREATAS({1, 2, 3}, …)` and `<`, `>=` failed with "No function matches signature '<String> = <Numeric Expression>'"; they now compare with the key, and the database gets a numeric condition on the key column. A column that shows names instead of the key refuses a number with a message naming its `.Key` column. Power BI was not affected: it sends numbers to the `.Key` column.

- **Once authentication is on, MCP agents that log in with OAuth from another machine need HTTPS.** Claude Code refuses an OAuth login whose token endpoint is plain `http://`, unless it is `localhost`; set up HTTPS as in `auth/README.md` (*HTTPS*) before connecting agents from other machines. `authentication.sh on` (Windows: `authentication.ps1 on`), the MCP tool `set_open_access` and setup say so when `PUBLIC_URL` is `http://` and not `localhost`. A user name and password (Basic) still work over HTTP; with authentication off nobody logs in.
- **Every installation runs with the authentication gateway and Keycloak;** `setup.sh` starts them.

### Upgrading

- **Rebuild while upgrading: `docker compose up -d --build --remove-orphans`.** The new server accepts the forwarded user only with the gateway's secret, which only the new gateway sends; upgraded without `--build`, the old gateway stays, and every request, also with authentication off, is refused with "Forwarded identity headers are accepted only from this server's authentication gateway". Running the command again with `--build` repairs it.

- **Images built on your machine are named after the compose project:** `<project>-auth-gateway:local`, `-auth-config`, `-auth-tokens` and `-auth-kerberos` (`<project>` is `COMPOSE_PROJECT_NAME`, by default the installation's directory name, e.g. `emondrian-community-auth-gateway:local`); they were `emondrian-auth-gateway:local` and so on, the same names for every installation on the machine, so building one could change what another ran. This upgrade builds them under the new names even without `--build`. The images under the old names are no longer used; once no other installation on the machine uses them, remove them with `docker image rm emondrian-auth-gateway:local emondrian-auth-config:local emondrian-auth-tokens:local emondrian-auth-kerberos:local`.

- **Run `./auth/scripts/init.sh --no-start` once** (Windows: `windows-setup.ps1`) before `docker compose up -d --build --remove-orphans`: it adds `EMONDRIAN_FORWARDED_SECRET` to `.env` and keeps everything else. Without it `docker compose up` stops with a message saying so, rather than starting a server that trusts nobody.

- **A right or a `<RoleMember>` that names a group by its plain name now grants nothing.** Write the path instead: `emondrian-admins` becomes `/emondrian-admins`. `./auth/scripts/apply-config.sh` lists every such entry it finds in `auth/emondrian/mondrian.properties` and in `schema/`, with the path to write; it changes no file. Your own `mondrian.properties`: rewrite the group names the same way.
- **Every user must have an account in Keycloak, users of external identity providers (Entra ID, Google, ...) included.** Signing in through a provider never creates an account any more (before, Keycloak kept such users only for their session); somebody without one is refused with a page saying to ask the administrator. Create the accounts (admin console, or the MCP tool `create_user` with the person's e-mail) and set `link_by_email: true` on a provider you trust to verify e-mail addresses, so that a sign-in links to the account with the same address; without it, only accounts linked by hand in the admin console get in. Users of Active Directory or LDAP are found in the directory as before. `store_users` is no longer read (apply-config.sh warns). **Before upgrading, create the accounts of everybody who signs in through a provider**, or they are locked out.
- **Kerberos logins forward groups by full path** like every other login (they forwarded a nested Keycloak group by its own name).
- **Personal access tokens issued before this release keep working** with their owner's current groups, by full path (read from Keycloak at use, not the names stored with the token). Without Keycloak (modes `oidc-direct`, `trusted-proxy`) a token still carries the groups stored at issue, and one issued before this release has no groups until it is issued again.
- Keycloak is switched to full group paths by `apply-config.sh` (also run by `setup.sh`); the realm is not re-imported.

## 2026.11.14.1

Server `10.0.89` · modules `0.0.0.106` · OLAP Client `1.2.3` · Dashboard `0.1.3` · entry `1.3.2` · authentication gateway and Keycloak (new)

Authentication, and modules `0.0.0.106` (were `0.0.0.105`) with the MCP tools for it. The server image, the web tools and the Dashboard are unchanged.

### Authentication

- **An authentication gateway with Keycloak** now sits in front of eMondrian and is the only published port. Browsers log in on a login page; Excel, Power BI, scripts and MCP agents send a user name and password (or a token). Users come from Keycloak itself, from Active Directory or another LDAP directory, or both. See `auth/README.md`.
- **It starts with authentication off** (`open_access` in `auth/identity.yml`): everybody who reaches the server gets in without logging in, as `guest` with all rights. Switch it on, without a restart, before others get access: `./auth/scripts/authentication.sh on` (Windows: `.\auth\scripts\authentication.ps1 on`); `off` and `status` likewise.
- **The switch is `auth/state/open_access.json`,** read by the gateway on each request, so it applies at once. `authentication.sh` writes it, and so do the MCP tools `get_open_access` and `set_open_access`. Anybody may switch authentication on; only a Keycloak administrator of the realm may switch it off.
- **No self-signed certificate is created.** For HTTPS, put your certificate and key into `auth/secrets/tls/` (`tls.crt`, `tls.key`); until then the gateway serves plain HTTP.
- **First login, once it is on:** `admin` with the password `0`, which must be changed at once. Add users and groups in Keycloak's admin console (`/auth/admin/`, realm `emondrian`).
- **Rights per group.** eMondrian receives the user name and the groups unchanged. Server rights are set per group in `auth/emondrian/mondrian.properties` (`emondrian-admins`, `emondrian-editors`, `emondrian-viewers` out of the box); roles in the schemas decide which data each user sees.
- **Setup** (`setup.sh`, `windows-setup.ps1`) now also needs `openssl`, and builds the gateway's images on the first run (a few minutes).

### Modules

- **MCP tools behind the authentication gateway,** acting as the person calling, with Keycloak deciding what they may do (the streamable endpoint `/emondrian/mcp`, logged in with a user name and password or a token):
  - users and groups: `list_users`, `get_user`, `list_groups`, `get_group_members`, `create_user`, `update_user`, `set_user_groups`, `create_group`;
  - the authentication switch: `get_open_access`, `set_open_access`.
- A Keycloak user needs Keycloak's own rights for these: `view-users`/`manage-users` for users and groups, and `realm-admin` to switch authentication off. Grant them in Keycloak's admin console (realm `emondrian`); switching authentication on needs none.

### Upgrading

- After `git pull`, run `./setup.sh` (Windows: `windows-setup.ps1`) once: it adds the new settings to `.env` and writes `auth/identity.yml` with authentication off, keeping what is already there. Behaviour stays open until you switch authentication on.

## 2026.11.14

Server `10.0.89` · modules `0.0.0.105` · OLAP Client `1.2.3` · Dashboard `0.1.3` · entry `1.3.2`

Server `10.0.89` (engine `9.3.0-emondrian.88`). The modules, the web tools, the Dashboard and the entry page are unchanged. These changes concern schemas with data roles (`<Role>` with a `<HierarchyGrant>`); without roles nothing changes.

### Server

- **DAX and Power BI work under a role that restricts a hierarchy.** The attribute hierarchies a restricted hierarchy's levels are built from now show the members of that level the role sees. Before, they had no access at all, so every DAX query on that dimension failed with "Illegal access to members of hierarchy" and Power BI's field list lost the columns. A grant written for the attribute hierarchy itself takes precedence. An attribute hierarchy that cannot be derived (a hidden key attribute) gets a message saying to grant it in the role.
- **ClickHouse: a role with more than `mondrian.rolap.maxConstraints` (1,000) members keeps its filter in the SQL**, when the connect string raises both `max_query_size` and `max_ast_elements` (the shipped connect strings do). Before, the filter was dropped and the whole level was read and filtered in memory; the values were right, but slow.
- **Faster totals under `rollupPolicy="partial"` with many granted members.** A role granting 2,000 members of one level took 169 s for an Airline × Year pivot; it now takes about 15 s (1,000 members: 35 s → 6 s).

## 2026.11.13

Server `10.0.88` · modules `0.0.0.105` · OLAP Client `1.2.3` · Dashboard `0.1.3` · entry `1.3.2`

Server `10.0.88` (engine unchanged, `9.3.0-emondrian.87`). The modules, the web tools, the Dashboard and the entry page are unchanged. Nothing changes in how the server behaves: every right stays open.

### Server

- **Administrative rights are set in `.env`, not in `mondrian.properties`.** The image's `mondrian.properties` no longer has a security section. The rights are `-Dmondrian.security.<right>=<roles>` options on `JAVA_TOOL_OPTIONS` in `.env`; `.env.example` explains them and carries a commented example. If you mount your own `mondrian.properties` with `mondrian.security.*` lines, they still work.

## 2026.11.12.2

Server `10.0.87` · modules `0.0.0.105` · OLAP Client `1.2.3` · Dashboard `0.1.3` · entry `1.3.2`

Server `10.0.87` (engine `9.3.0-emondrian.87`, was `10.0.86`). The modules, the web tools, the Dashboard and the entry page are unchanged; `docker-compose.yml` changes only the server image tag. Out of the box nothing changes: every right stays open.

### Engine

- **A new format for server rights in `mondrian.properties`.** A right is now one line naming the roles that hold it, `mondrian.security.<right>.<value>=<role>,<role>`, with the rights `schema.read`, `schema.write`, `database.read`, `database.manage`, `logs.read`, `license.manage` and `impersonate.allow`. A role is a user name or a group name. A right with no line stays open to everyone; a right with a line goes only to the roles on it (`write` and `manage` include `read`); an empty line gives it to nobody. `mondrian.security.defaultRole` names the role of a caller who is not named on any line. The image's own file sets `mondrian.security.defaultRole=admin` and keeps every right commented out, so nothing is enforced until you uncomment one.
- **The old `mondrian.security.role.<role>.*` keys are no longer read.** If your own `mondrian.properties` still has them, or has a key the server does not know, the server logs an error for each such key and refuses every server right until the file is corrected. Rewrite them in the new format before upgrading.

## 2026.11.12.1

Server `10.0.86` · modules `0.0.0.105` · OLAP Client `1.2.3` · Dashboard `0.1.3` · entry `1.3.2`

Server `10.0.86` (engine `9.3.0-emondrian.86`, was `10.0.85`). The modules, the web tools, the Dashboard and the entry page are unchanged; `docker-compose.yml` changes only the server image tag.

### Engine

- **Numbers written with an exponent in a filter.** A `Filter` that compares a measure with a number written with an exponent, such as `[Measures].[Unit Sales] > 1E+9` or `> 5E+4`, failed with "Expected to get decimal, but got 1E+9". It now returns the same result as the number written out (`> 50000`).

## 2026.11.12

Server `10.0.85` · modules `0.0.0.105` · OLAP Client `1.2.3` · Dashboard `0.1.3` · entry `1.3.2`

Modules `0.0.0.105` (were `0.0.0.104`). The server image, the web tools, the Dashboard, the entry page and `docker-compose.yml` are unchanged.

### Synthetic catalogs

- **Fact tables with degenerate dimensions.** This fixes a cube whose fact table holds a dimension's columns itself (for example an order status or an order date on the orders table) next to a foreign key to a separate dimension table. Its synthetic fact table had too few rows, and most of its foreign keys pointed at no member. Now such a fact table:
  - gets the usual fact size;
  - has foreign keys that always point at real dimension rows;
  - has the degenerate dimensions' members drawn per row, every member at least once;
  - has real dates on a date dimension held on the fact table.
- **FoodMart and OnTime.** Their synthetic catalogs are unchanged. A catalog with this kind of cube needs `generate_synthetic_catalog` again to get the corrected data.

## 2026.11.10.1

Server `10.0.85` · modules `0.0.0.104` · OLAP Client `1.2.3` · Dashboard `0.1.3` · entry `1.3.2`

Modules `0.0.0.104` (were `0.0.0.103`). The server image, the web tools, the Dashboard, the entry page and `docker-compose.yml` are unchanged.

### Apache Ossie semantic models

- **Two new MCP tools.** An agent writes a catalog's cube as an Apache Ossie model, or builds a cube from one; the server checks the result.
  - `get_ossie_guide` gives the rules for both directions.
  - `validate_ossie` checks a document for a catalog:
    - against the spec's JSON Schema (`0.3.0.dev0`, a draft);
    - its names against each other;
    - its datasets, fields and metrics against the database, without reading a row;
    - each metric's total against the matching measure's total from the cube.
- **Where totals are compared.** Only on catalogs agents may read, and only over the tables and views the cube is built on.
- **What a model leaves out.** An Ossie model carries no hierarchies, roles or row restrictions, so an exported document has no access rules.
- **Spec 0.2 documents.** Today's converters write spec `0.2`; the guide explains how to bring such a document to `0.3.0.dev0`.

## 2026.11.10

Server `10.0.85` · modules `0.0.0.103` · OLAP Client `1.2.3` · Dashboard `0.1.3` · entry `1.3.2`

Modules `0.0.0.103` (were `0.0.0.102`). The server image, the web tools, the Dashboard, the entry page and `docker-compose.yml` are unchanged.

- **`delete_catalog` no longer deletes a catalog with `agentAccess="synthetic-only"`.** The rule is part of the catalog's entry in `datasources.xml`. An agent could delete the catalog and register it again with `save_catalog` under the same name, connect string and schema, and the new entry no longer kept agents from its real data. Such a catalog is now removed by a person. Its `<Catalog> (synthetic)` can still be deleted on its own. A catalog with `agentAccess="none"` was already invisible to agents, and the server-wide setting was never affected.

## 2026.11.09.2

Server `10.0.85` · modules `0.0.0.102` · OLAP Client `1.2.3` · Dashboard `0.1.3` · entry `1.3.2`

Modules `0.0.0.102` (were `0.0.0.101`). The server image, the web tools, the Dashboard, the entry page and `docker-compose.yml` are unchanged.

- `ENABLE_SERVICE_DASHBOARD=false` in `.env` now turns off the MCP dashboard tools as well as the `/dashboard/` page. Before, an agent could still create dashboards through MCP with the page off.
- `delete_catalog` no longer deletes a catalog when it cannot check whether dashboards read it, for example when the key with `DASHBOARD` has expired or the Dashboard does not answer. It says why; `ignoreDashboards=true` deletes anyway. Before, such a delete went ahead and could leave dashboards reading a catalog that was gone.
- The MCP dashboard tools no longer describe dashboards as part of eMondrian Enterprise.

## 2026.11.09.1

Server `10.0.85` · modules `0.0.0.101` · OLAP Client `1.2.3` · Dashboard `0.1.3` · entry `1.3.2`

OLAP Client `1.2.3` (was `1.2.0`) and the Dashboard application, new in Community. The server, the modules, the Schema Editor and Catalog Editor (`1.1.0`) and the entry page are unchanged.

### Dashboards

- The `dashboard` service serves dashboards at `/dashboard/`, built by an AI agent through the MCP dashboard tools. Until now those tools answered that dashboards were part of eMondrian Enterprise.
- It needs a licence key including `DASHBOARD` in `modules/`. Dashboards are kept in the `dashboard_data` volume.
- `ENABLE_SERVICE_DASHBOARD=false` in `.env` turns the route off. Like the rest of Community, the dashboards have no users or access control.

### OLAP Client

- **Pivot tables with two or more hierarchies on rows.** Every row hierarchy after the first was drawn inside the data cells, shifted by the width of the ones before it, and row headers did not stay in place when scrolling sideways.
- **Members with an empty name** (a `NULL` or empty key) read "(blank)" instead of their unique name, such as `[Origin Airport.Origin State].[]`, in the table and in the copied or downloaded one.
- **Long row groups.** Scrolled into a group, the top visible row repeats the group's member, so it never scrolls out of sight.

## 2026.11.09

Server `10.0.85` · modules `0.0.0.101` · web tools `1.2.0` · entry `1.3.2`

Modules `0.0.0.101` (were `0.0.0.100`) and `schema/Foodmart.xml`. The server image, the web tools, the entry page and `docker-compose.yml` are unchanged.

### Schemas: the classic form is obsolete

- New schemas use the attribute model (`<DimensionAttribute>`). A classic dimension, one with no `<DimensionAttribute>`, still loads and answers MDX, but `validate_schema`, `save_schema` and `save_catalog` name it in a warning. `get_cube_authoring_guide` says the same.
- DAX and Power BI need the attribute model. A DAX query naming a classic dimension's column now says so, instead of "Hierarchy … have not found".
- `schema/Foodmart.xml` no longer has `Store_my`, an unused classic dimension over a table the database does not have.

### Connecting a new database with an agent

- `save_catalog` without `xml`, for a catalog with no schema file yet, writes an empty schema and registers the catalog, so `describe_source` and `validate_source_sql` work before the cube is written. It used to refuse.
- Right after `save_catalog` or `save_schema`, `get_schema`, `validate_schema`, `add_time_measures` and `list_catalogs` see the new schema. For a few seconds they used to answer "Schema resource not found", or read the previous version.
- `validate_schema` with `checkSource`:
  - looks tables up in the catalog's own database by their exact name. On MySQL and MariaDB it searched every database on the server and also tried other letter cases, so a table could pass because another database had one of that name;
  - a name in the wrong case is an error that gives the database's spelling;
  - checks the columns of attribute-model dimensions against the dimension's own table.
- On MySQL and MariaDB, `describe_source`'s `schema` is the database name; it used to list every database's tables.
- An error that quotes a table with its database name (MariaDB: `Table 'db.table' doesn't exist`) keeps the name instead of showing `'?'`.

## 2026.11.08.3

Server `10.0.85` · modules `0.0.0.100` · web tools `1.2.0` · entry `1.3.2`

Modules `0.0.0.100` (were `0.0.0.99`). The server image, the web tools, the entry page and `docker-compose.yml` are unchanged.

### Deleting a catalog through MCP

- **`delete_catalog`** deletes a catalog in one call: its entry in `datasources.xml`, its schema file, its `<Catalog> (synthetic)` catalog with the generated schemas, and the generated `syn_*` databases. No restart is needed; the catalog is gone for the next request, and a session that still had it open fails on its next query.
- The deletion is permanent: nothing is kept aside. Keep your schemas in git if you may want them back; synthetic data can be generated again.
- A schema file that another catalog also uses is kept, and the answer says which catalog uses it. Given `<Catalog> (synthetic)`, only the synthetic catalog and its data are deleted.
- With the Enterprise Dashboard application, a catalog that dashboards read is not deleted unless `ignoreDashboards` is true, and the dashboards are named in the answer; they are never changed.
- **`delete_schema`** deletes a schema file under `/WEB-INF/schema/` that no catalog uses any more.
- Both need the same rights as `save_catalog`, and a server started with `-Demondrian.mcp.readOnly=true` does not offer them.

## 2026.11.08.2

Server `10.0.85` · modules `0.0.0.99` · web tools `1.2.0` · entry `1.3.2`

Modules `0.0.0.99` (were `0.0.0.98`). The server image, the web tools, the entry page and `docker-compose.yml` are unchanged.

### Licence keys

- **No licence change needs a restart.** Until now a key that had passed once was used until the server restarted, so an expiry or a replaced key waited for a restart. Now, for each module, the server uses the first key in `modules/` that is valid, includes the module and is within its dates. A new key works from the next request; an extension or a key placed beside the current one takes over when the current one expires, without a gap; an expiry takes effect at the expiry time; a deleted key, or one with fewer modules, stops counting within an hour.
- Old keys can stay in `modules/`: an expired or wrong-module key is skipped.
- The "No eMondrian licence found" message now ends with "A free 30-day evaluation key is available at https://emondrian.com/license"; it no longer lists the modules the evaluation key includes.

## 2026.11.08.1

Server `10.0.85` · modules `0.0.0.98` (now with `synthetic`) · web tools `1.2.0` · entry `1.3.2`

The server image, the web tools and the entry page are unchanged. `modules/` now includes the synthetic module, and `docker-compose.yml` gains a one-time `synthetic-init` service.

### Synthetic catalogs

- **The synthetic module is part of Community**, under a licence key that includes `SYNTHETIC`, as DAX needs one that includes `DAX`. New evaluation keys include it; a key issued earlier keeps the modules it was issued with, so get a new one to try it.
- A synthetic catalog, `<Catalog> (synthetic)`, has a real catalog's cubes, dimensions, measures and roles over generated data. An agent builds it with `generate_synthetic_catalog` and follows it with `synthetic_catalog_status`. Nothing is generated on its own.
- Generated data goes to the bundled ClickHouse, into `syn_*` databases, through two users that cannot read the real data there. `setup.sh` (and `windows-setup.ps1`) creates their passwords in `.env` as `EMONDRIAN_SYN_WRITER_PASSWORD` and `EMONDRIAN_SYN_READER_PASSWORD`. **Upgrading:** run `./setup.sh` once, or set both in `.env` yourself, then `docker compose up -d`. Without them the server starts as before and synthetic catalogs cannot be generated.
- If you load a database of your own into the bundled ClickHouse, add a `REVOKE` for it to `clickhouse/init-scripts/init-synthetic.sh`.

### What an agent sees: an option, off by default

Agents read real data, as before, unless you turn the option on. Nothing in `datasources.xml` or `.env.example` turns it on.

- **On, for one catalog:** add `agentAccess="synthetic-only"` to its `<Catalog>` in `datasources.xml` (or call `generate_synthetic_catalog` with `"restrictSource": true`). It applies from the next MCP call; restart the eMondrian service if your editor replaced the file.
- **On, for every catalog:** add `JAVA_TOOL_OPTIONS=-Demondrian.mcp.agentAccess=synthetic-only` to `.env` and run `docker compose up -d --force-recreate eMondrian`.
- **Off:** remove the attribute (or set `agentAccess="real"`), or remove the `JAVA_TOOL_OPTIONS` line and recreate the service. Where both are set, the stricter one applies.

When it is on, the structure tools work on the real catalog and the tools that return values or member names refuse and point to `<Catalog> (synthetic)`, as described in 2026.11.08. The README's "Synthetic catalogs" section has the details.

## 2026.11.08

Server `10.0.85` · modules `0.0.0.98` · web tools `1.2.0` · entry `1.3.2`

Server `10.0.85` (engine `9.3.0-emondrian.85`, was `10.0.84`) and modules `0.0.0.98` (were `0.0.0.97`). The web tools and the entry page are unchanged. `docker-compose.yml` gains an optional `env_file: .env` and two directories, `drivers/` and `share/`, which `setup.sh` creates; run `mkdir -p drivers share` if you upgrade without it.

### Connecting a new database through MCP

- **Credentials in `.env`.** Put a database's user and password or token in `.env` as `EMONDRIAN_SRC_<NAME>_USER`, `_PASSWORD` or `_TOKEN` and restart the server. A connect string names them as `${env:EMONDRIAN_SRC_SALES_PASSWORD}`, and the value is read only when a connection opens. `save_catalog` refuses a connect string with a password or token written into it, and one that names a variable that is not set. MCP answers, errors and `read_logs` included, show `***` instead of these values. New tool `list_source_credentials` lists the variables and whether each is set, never their values.
- **JDBC drivers at run time.** New tool `install_driver` adds a driver jar from Maven Central coordinates, an https URL on an allowed host (`emondrian.drivers.allowedHosts`, Maven Central by default) or the share. The jar's SHA-256 is required, and for Maven it must also match the repository's own checksum. Installed jars are kept in `drivers/` and loaded without a restart, and again at every start. A driver the image already includes (PostgreSQL, ClickHouse, HSQLDB) is refused with the class name to use. `list_drivers` lists what is installed. `install_driver` is not offered on a read-only server.
- **The share.** `share/` is mounted read-only at `/share`. Put a file there and a tool can use it as `share:path/to/file`; `list_shared_files` lists them. Paths that leave the share are refused.
- **The source's structure, not its data.** `describe_source` lists a database's schemas, tables, columns, types and keys; `validate_source_sql` checks a query or an expression without fetching a row; `validate_schema` with `checkSource: true` checks a schema's tables, columns and views against the database. None of them returns rows, row counts, defaults or statistics.

### What an agent sees of a catalog's data

What an agent sees of a catalog's data is a setting. By default an agent reads a catalog's data like any other client. For an agent to see only the schema and synthetic data, set `agentAccess="synthetic-only"` on the `<Catalog>` in `datasources.xml`, or `-Demondrian.mcp.agentAccess=synthetic-only` for every catalog on the server. The server-wide setting is the one to use where a whole server holds real data.

On a synthetic-only catalog the structure tools (`get_schema`, `save_schema`, `validate_schema`, `save_catalog`, `describe_source`, `validate_source_sql`) now work, so an agent can build a cube on a new database. The tools that return values or member names (`execute_query`, `describe_cube`, `get_csdl`, the Power BI report tools, dashboards) refuse and point to `<Catalog> (synthetic)`. `list_catalogs` lists such a catalog with a note. Without synthetic catalogs on the server, the structure tools still work and the data tools still refuse. Excel, Power BI and the web client are not affected.

Limits worth knowing: on a synthetic-only catalog `validate_source_sql` refuses nested queries (subqueries, derived tables, `WITH`) on every database, because a database can evaluate a subquery before the check's row filter and return its values in an error message. On ClickHouse this applies to every catalog. Errors from structure tools on such a catalog keep only quoted text the agent sent itself. `save_catalog` recognises a restricted catalog's database only by the same JDBC address.

### Fixes

- Synthetic catalogs: a cube whose dimensions are classic hierarchies over their own tables (no attribute model) got a two-row fact table with its measures as text, and every query on it failed.

## 2026.11.07.2

Server `10.0.84` · modules `0.0.0.97` · web tools `1.2.0` · entry `1.3.2`

Modules `0.0.0.97` (were `0.0.0.96`). The server image, the web tools and the entry page are unchanged.

### DAX

- **`ASC` and `DESC` in `TOPN` and `SAMPLE`.** `TOPN(10, 'Table', [Measure], DESC)` was a syntax error: the keywords were accepted only after `ORDER BY`. They now work wherever a sort order goes, in any case, and mean the same as the numbers `0` (descending) and `1` (ascending) that Power BI writes.

### Power BI reports from MCP

- `make_visual` describes the order of conditional-formatting rules plainly: list them as Power BI Desktop's Rules dialog shows them, top to bottom.

## 2026.11.07.1

Server `10.0.84` · modules `0.0.0.96` · web tools `1.2.0` · entry `1.3.2`

Modules `0.0.0.96` (were `0.0.0.95`). The server image, the web tools and the entry page are unchanged.

### Power BI reports from MCP

- **Tooltips.** A column or bar chart takes measures in `Tooltips`, shown when a bar is hovered. `sort` can name one of them, which sorts a chart by a measure it does not show.
- **Conditional formatting in tables and matrices.** `conditionalFormatting` colours a measure's background as a gradient from lowest to highest, colours its background or font by rules on the measure itself or on another measure, or adds data bars (tables). List the rules as Power BI Desktop's Rules dialog shows them, top to bottom: where two match, the later one wins.
- **Tooltip pages.** `make_page` with `"tooltip": true` makes a 400 x 300 page that a chart shows on hover, filtered to the hovered bar; the chart names it with `"tooltipPage"`. The page's visuals are placed for that size.

### Power BI visuals

- On a live connection, Power BI offers the classic card, slicers on a column and separate charts.

## 2026.11.07

Server `10.0.84` · modules `0.0.0.95` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.84` (was `10.0.74`), modules `0.0.0.95` (were `0.0.0.89`). The web tools and the entry page are unchanged.

### Power BI

- **Selecting a value in a Top N chart.** Clicking a bar in a chart limited to its Top N showed the Top N's total in the other visuals instead of the clicked value's, and prior-year and plan columns were blank for it. The selection is now the clicked value within the Top N, for every measure.
- **Slicer lists follow the other slicers.** A slicer on one attribute listed every value even when a slicer on another attribute of the same dimension was set (every city under a state filter). It now lists only the values that exist together with the selection, as Analysis Services does.
- **Several values selected in a slicer.** Visuals that filter on the slicer's own field failed under a slicer with more than one value selected; they now show the numbers.
- **Top N over two fields** with fewer rows of data than N could return wrong rows; it returns the rows with data, then the rest.
- **Faster pages under slicers.** Cells and Top N filters read under slicers use the cube's aggregate tables where one carries the slicer's columns; a page that took seconds can take a fraction of one. Before, a Top N under slicers could pick an aggregate table it could not join and run for minutes.
- **Filters:** `'T'[C] IN {"a", "b"}`, and `= BLANK()` / `<> BLANK()` on an attribute with empty values.

### DAX for hand-written queries

- New: `SELECTEDVALUE`, `HASONEVALUE`, `REMOVEFILTERS`, `VAR ... RETURN`, `DATEDIFF`, `EOMONTH`, `WEEKDAY`, `ROUNDUP`, `ROUNDDOWN`, `CEILING`, `FLOOR`, `MOD`, `LOG`, `EXACT`, `SUBSTITUTE`, and `SUM`/`AVERAGE`/`MIN`/`MAX`/`COUNT`/`DISTINCTCOUNT` of a column, which answer with the measure to use.
- `REPLACE` replaces by position, as in DAX (it found and replaced text).
- `VALUES` and `COUNTROWS` follow the filters in effect; `CALCULATE` takes OR and IN conditions, `ALL('T')`, `ALL(c1, c2)`, `KEEPFILTERS` and conditions over several columns. `SAMPLE(n, ...)` returns n rows.
- Forms that are not supported give a clear error that quotes the expression, instead of being ignored.

### Excel and MDX

- **`NON EMPTY` in Excel pivots.** With subtotals in a pivot, rows came back grouped in the wrong order. A calculated measure that sets a member of a field on the rows (for example, a measure fixed to one year) lost rows that had values. Both are fixed.
- **`NON EMPTY` with measures that use their own aggregate function** (`aggregatorImplementation`) returned no rows for crossjoins whose combinations had data.
- A cache flush now also clears the cells read under a subselect.

## 2026.11.05.1

Server `10.0.74` · modules `0.0.0.89` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.74` (was `10.0.73`), modules `0.0.0.89` (were `0.0.0.85`). The web tools and the entry page are unchanged.

### Server

- **Power BI filters on attributes with empty values.** Clicking a row or a slicer value in Power BI on an attribute that has empty (NULL) members put an error message in the cells ("Expected value of type STRING; got value '#null'") instead of the numbers. The empty member is now passed over, as any member that does not match.
- **Prior-year and plan columns under Power BI slicers.** A calculated measure that reads another year or another version (prior year, plan) showed the right totals but was empty on every row of a matrix or chart once slicers were set, because its cells were read together with the actual's and under the actual's year. They are now read under their own coordinates, as the same calculation already did with a `WHERE` clause.

### Power BI reports from MCP

- **Single-select slicers.** A slicer with `"singleSelect": true` lets the reader pick one value at a time. It needs a `selection` (one value, or `{"latest": true}`), because Power BI Desktop otherwise selects the first value when the report opens, even one with no data.
- **Totals off.** `"totals": false` turns off a matrix's subtotals and grand totals; `{"rows": false}` or `{"columns": false}` turns off one side. On a table it removes the total row.
- **Cards fit their value.** A card is as wide as its value when the page opens. When the cards do not fit beside the slicers, they get a row of their own, so a long figure such as `1,464,108,407.19` is no longer cut off.
- **Measure folders.** A measure's `displayFolder` now groups it in Power BI's Data pane; `A\B` gives a subfolder.

## 2026.11.05

Server `10.0.73` · modules `0.0.0.85` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.73` (was `10.0.72`), modules `0.0.0.85` (were `0.0.0.84`). The web tools and the entry page are unchanged.

### Server

- **Power BI slicers on a virtual cube.** In a virtual cube, a measure wrapped in `ValidMeasure` failed when a Power BI slicer was set on a dimension its own cube does not have, and the visual showed "Error fetching data". Power BI sends every slicer as a subselect, which now leaves such a measure unrestricted, as the same member in a `WHERE` clause always did. Slicers on dimensions the measure's cube has still filter it.
- **Schema validation of virtual cubes.** `validate_schema` now checks the attributes of `VirtualCube`, `CubeUsage` and `VirtualCubeMeasure`. `ignoreUnrelatedDimensions` on a `VirtualCubeMeasure`, where the server ignores it, gets a warning that says it belongs on `<CubeUsage>`.

### MCP

- The cube authoring guide explains both, in its section on several fact tables.

## 2026.11.04.4

Server `10.0.72` · modules `0.0.0.84` · web tools `1.2.0` · entry `1.3.2`

Modules `0.0.0.84` (were `0.0.0.83`). The server image, the web tools and the entry page are unchanged.

### Power BI

- **A matrix keeps its rows when the cube's default measure is empty.** A matrix with rows and columns kept a row only when the cube's default measure (its first measure) had data, not the measures the matrix shows. On a cube whose first measure is empty for some rows, those rows were dropped, and a matrix could show only its total. The measures in the visual now decide.

## 2026.11.04.3

Server `10.0.72` · modules `0.0.0.83` · web tools `1.2.0` · entry `1.3.2`

Modules `0.0.0.83` (were `0.0.0.82`), `docker-compose.yml` and the setup scripts. The server image, the web tools and the entry page are unchanged.

### MCP

- **Power BI projects get the address Desktop connects to.** `make_project`'s `dataSource` is the XML/A address Power BI Desktop uses to reach this server, which is often another machine than the one eMondrian runs on. Its description now says so and tells the agent to ask you when it does not know the address; an agent used to guess `http://localhost:8080/emondrian/xmla`, and Desktop could not open the project without an edit. Tell the agent the address, e.g. `http://my-server/xmla`, when you ask it for a project.

### Setup

- **A `.env` with only some settings works.** A `.env` holding just `EMONDRIAN_PORT` left the front door without `/xmla`, the tools and MCP (all 404) while the setup script said "ready". Every route is now on unless `.env` turns it off; the setup scripts list the settings `.env` leaves out, and stop with an error when `/xmla` does not answer.

## 2026.11.04.2

Server `10.0.72` · modules `0.0.0.82` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.72` (was `10.0.70`). The modules, web tools and entry page are unchanged.

### Server

- **Clearer messages for mistyped MDX.** `[Store].[Store State].Members()` with parentheses failed with a bare `UnsupportedOperationException`; it now says `No function matches signature '<Level>.Members()'`. A bracket or a quote left open (`[Unit Sales` with no `]`) reached the client as "Unknown Error"; it is now a syntax error that says the bracket or quote is not closed.
- **A no-break space is whitespace.** A query copied from a web page or a document often carries no-break spaces, which were a syntax error. They are now read as ordinary spaces.
- **Quieter start.** The server no longer logs failed registrations for library classes bundled in the MCP module at every start.

## 2026.11.04.1

Server `10.0.70` · modules `0.0.0.82` · web tools `1.2.0` · entry `1.3.2`

Modules `0.0.0.82` (were `0.0.0.81`). The server image, the web tools and the entry page are unchanged. Recommended for anyone using the time measures of 2026.11.04 in Power BI.

### Time intelligence in Power BI

- **A month with no data of its own stays in the table.** In a table of months with a one-year slicer, Power BI keeps a row while any of its measures is not blank. That check read the measures without the slicer's year, so a month with no sales but a year-to-date value (December, in a year whose data ends in November) was missing. It is there again, with its year-to-date, same-period-last-year and rolling values.
- **The total row shows the year.** Power BI computes a table's total over the months it shows, and the time measures took that for a chosen month and were blank. The total row now shows the year's values: year-to-date, same period last year and year-over-year change, with no rolling value. Time measures created with `add_time_measures` before this release keep the old formula; delete them and run the tool again to get the new one.
- **Several years in an MDX `WHERE` set** make the time measures fail with "the coordinate for the '[Time.Year]' hierarchy contains a set", as in Analysis Services. A subselect, which Excel sends for several years, works. The cube authoring guide now says so.

## 2026.11.04

Server `10.0.70` · modules `0.0.0.81` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.70` (was `10.0.63`), modules `0.0.0.81` (were `0.0.0.76`). The web tools and the entry page are unchanged.

### Time intelligence

- **Time measures in the schema.** The cube authoring guide (`get_cube_authoring_guide`) has a new section on year-to-date, quarter-to-date, same period last year, previous year, year-over-year change and rolling three months, written as calculated members. They give the same numbers in Excel, which uses the user hierarchy, and in Power BI, which uses the attribute hierarchies. A distinct count over a year to date is one query over those months, not the sum of the months. Ratios are built from the time measures of their parts, never by aggregating the ratio itself.
- **New MCP tool `add_time_measures`.** It writes those measures for the stored measures you name, with the cube's own hierarchy names. It previews by default and changes the schema only with `save=true`. It is registered with the other write tools, so a server started with `emondrian.mcp.readOnly=true` does not offer it. It needs a time hierarchy with an All member and a month level; a week hierarchy beside it is left out.
- **Power BI: a year chosen in a slicer reaches the time measures.** With one year chosen and months on the visual, year-to-date, same period last year and rolling measures use that year. With several values chosen there is no single period, so the time measures are blank, while plain measures add up over the selection.
- For year-to-date and other time calculations in Power BI, use the time measures in the schema above.

### Server

- **Filters on the bundled FoodMart database return the right members.** A filter whose condition uses no measure, such as `Filter([Time].[Month].Members, 1 = 0)`, returned every member, and an aggregation over it returned the unfiltered total. The condition is now applied.
- **An empty distinct count is empty.** A distinct count aggregated over an empty set returned `1.2345E-8`, which showed as `0`. The cell is now empty.
- **Time calculations under a slicer.** A calculated member that reaches into another year, such as the same month last year or a rolling window across January, now gets that year under a subselect on the year. The cells on the axes are still restricted to the selection.
- **A numeric key written as `1998.0`** (as Power BI sends it) now matches the member with key `1998` on ClickHouse.
- **Comparing a member's name with text on a numeric key** (`[Time].[Month].CurrentMember.Name = "x"`) is no longer a SQL error.
- **Calculated members with an explicit `MEMBER_ORDINAL`** no longer make the schema fail to load with "Ordinal N is not unique" when other calculated members are added.
- **`validate_schema` warns about out-of-order cube elements.** A `<CalculatedMember>` after a `<DrillThroughAction>` (or any child of a cube out of the declared order) is ignored when the schema is read; the validator now says so.
- **Boolean keys** are read as booleans, not `0`/`1`, so captions are right, filters on them work and Power BI sorts them correctly.
- **Member names returned by the server parse back.** On a dimension whose attribute hierarchy carries the dimension's own name, a unique name returned by the server (from `TopCount`, say) was not found when sent back, and a calculated member defined there could be referred to by one spelling only. Both spellings now work.
- **A measure filter with a custom aggregate function** (`aggregatorImplementation`, such as `uniqExact`) uses that function in the SQL it sends.
- **Parallel queries and cancels** no longer fail now and then with `ConcurrentModificationException`, and ending a session the server no longer has is not logged as an error.
- **Metrics:** the open-connections gauge (`emondrian_connections`) has samples again, and the query metrics carry a `language` label, `MDX` or `DAX`.

### Power BI

- **A model with an attribute named `<X> Key`** no longer collides with the hidden key property of `X`, which made Power BI refuse the model.
- **DAX resolves hierarchies and levels by object.** On a dimension whose attribute hierarchy carries the dimension's own name, totals (`ROLLUP`) failed and columns could return the All member. A level named differently from the attribute it is built on is a column again.
- `make_page` and `make_project` write an empty key as `null`.

## 2026.11.02.1

Server `10.0.63` · modules `0.0.0.76` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.63` (was `10.0.62`), modules `0.0.0.76` (were `0.0.0.74`). The web tools and the entry page are unchanged. Upgrading is recommended for every installation that connects Claude or another current MCP client.

### MCP

- **Claude can connect again.** Since about 21 October 2026, Claude clients (claude.ai, the desktop app, Claude Code) have sent new optional fields in their first `initialize` request. The MCP server rejected them, so every connection failed with HTTP 400 `Unrecognized field "form"` and the connector reported it could not reach the server. The server now ignores fields it does not know, as the protocol intends, so later additions do not break connecting either.

### Server

- **Queries no longer leave engine connections open.** Every MDX or DAX query, and every cancel request, used to leave one internal connection behind until the next full garbage collection, so the open-connections count only ever grew. They are now closed when the request ends.
- **A failed request no longer leaves its session open.** A request sent without a session gets a temporary one, and after an error it stayed open until the idle timeout (`mondrian.server.IdleOrphanSessionTimeout`, one hour by default). It is now closed whether the request succeeds or fails.

## 2026.11.02

Server `10.0.62` · modules `0.0.0.74` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.62` (was `10.0.58`). The modules, web tools and entry page are unchanged.

### Power BI Service

- **Scheduled refresh through the on-premises data gateway works.** Before a refresh, the Service checks the model for changes. It sends a system-table query and asks for the server description, and both answers now match what Analysis Services returns. Refreshes had been failing with `FailedDeserializeSchema`; dashboard tiles now refresh on their own.
- **System-table (DMV) queries** such as `SELECT [LAST_SCHEMA_UPDATE] FROM $SYSTEM.MDSCHEMA_CUBES` return only the selected columns, as a query result. `SELECT *` is accepted, column names are case-insensitive, and an unknown column is an error. `DBSCHEMA_CATALOGS.DATE_MODIFIED` is the time the schema was loaded.
- **The server description** (`DISCOVER_XML_METADATA`) can be read by Microsoft's AMO/TOM client libraries. It reports a real edition and the server mode, and lists the databases.

### Data sources

- **Credentials can come from the environment.** A connect string in `datasources.xml` may contain `${env:EMONDRIAN_*}` placeholders. They are resolved when the connection is made, so the file is served and saved exactly as written, without the secret.

## 2026.10.30

Server `10.0.58` · modules `0.0.0.74` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.58` (was `10.0.57`). The web tools and the entry page are unchanged. Upgrading is recommended for every installation that exposes the MCP endpoint.

### MCP

- **`execute_query` validates its `cube` argument.** It must be the exact name of a cube in the catalog; anything else is refused with the list of the catalog's cubes.
- **Catalog arguments must be strings**, and a tool that requires `catalog` refuses a call without one before doing anything else.

### MCP traffic log

The MCP server now writes every message between it and agents to `logs/mcp-audit.log`, one JSON object per line, both directions:
- the session, the client and its user agent, and the client network;
- the tool, catalog, cube and query;
- the status, error, duration, size and rows.

- **On by default, in `metadata` mode**: no tool arguments or results, but the query text is kept. `full` adds them; `off` turns the log off (`emondrian.mcp.audit`).
- **Client addresses are truncated before writing**: IPv4 to /24, IPv6 to /48, on by default (`emondrian.mcp.audit.truncateIp=false` keeps full addresses).
- **The local file rotates at 50 MB**, and rotated files are deleted after 30 days.
- Secrets and licence file names are redacted, and `read_logs` does not expose the log.

See [MCP traffic log](README.md#mcp-traffic-log) in the README for the settings, the event format and how to ship it to Loki or ELK.

## 2026.10.29

Server `10.0.57` · modules `0.0.0.71` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.57` (was `10.0.51`). The web tools and the entry page are unchanged.

### Power BI Service through the on-premises data gateway

- **The gateway's connection properties are accepted.** `EffectiveUserName`, `Roles` and `CustomData` no longer fail the request.
- **Rowset schemas declare the `xmlDocument` type**, which the Service's schema check required.
- **XML/A property names are case-insensitive**, and unknown properties are ignored (logged once) instead of failing the request.
- **`mondrian.xmla.providerVersion`** sets the server version reported in `DISCOVER_PROPERTIES` and `DISCOVER_XML_METADATA`. The default is unchanged.

### DAX, as Power BI visuals send it

- A measure referenced as `[Flights]` in a query that also defines a column named "Flights" resolves to the measure (it used to overflow the stack).
- Matrix subtotals: `ROLLUP` uses the All member of the hierarchy the query names, so a matrix on Day of Week or Distance Group renders its totals.
- An attribute hierarchy named after its dimension gets a unique name of its own, so it no longer clashes with the dimension's user hierarchy.
- `SUMMARIZECOLUMNS` with `ROLLUPADDISSUBTOTAL` returns its subtotal rows and flag columns; table constructors `{ … }` and `TREATAS` over them are supported; `ISINSCOPE` is false on subtotal rows.
- A drill-through combined with a "contains" filter on the same column no longer fails.
- A text filter on a column whose key is numeric (Quarter) no longer fails with a type error.
- A Top N visual filter is applied before a table's row limit, so the table shows the top N rows.
- "Show items with no data" (`GENERATEALL`) is supported.
- The field list leaves out measures the caller's role cannot access.
- The OnTime sample shows names, not keys, for Quarter, Month, Day of Week and Distance Group.

### Power BI reports from MCP

- **New visual types for `make_visual`, `make_page` and `make_project`:** gauge, scatter (with Size and Play), stacked area, area, stacked column, 100% stacked column, ribbon, waterfall, funnel, donut and treemap; a line chart takes a second axis (`Y2`).
- **`colors`** sets fixed colours for a chart's legend members or categories; **`averageLine`** draws an average line on a line chart.

### Notes

- Time intelligence comes from time measures in the schema: see *Time intelligence* in 2026.11.04.
- DAX needs a licence key including `DAX`. A free 30-day evaluation key is at https://emondrian.com/license: put the `.lic` file into `modules/` next to `docker-compose.yml`; no restart is needed. The MCP tools are free with Community from 2026.11.16.

## 2026.10.27.4

Server `10.0.51` · modules `0.0.0.64` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.51` (unchanged). The web tools and the entry page are unchanged.

### Improved

- **Power BI reports from MCP: `arrange_page` keeps charts wide enough.** Given the page's `catalog` and `cube`, it counts each line and column chart's categories, as `make_page` does, and gives it the width they need. Without them it says that no width was checked; `make_visual`'s result names the call to make.
- **Power BI reports from MCP: charts wrap into a second row** when one row cannot give every chart the width its categories need, for new pages and re-arranged ones alike.

## 2026.10.27.3

Server `10.0.51` · modules `0.0.0.63` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.51` (unchanged). The web tools and the entry page are unchanged.

### Improved

- **Power BI reports from MCP: a chart as wide as its categories.** A line or column chart gets 31 px per category on its axis, counted on the server under the page filters and the slicers that filter it, so a line of 30 years is 930 px and shows every year instead of scrolling. The other charts in the row share the rest; when a row cannot fit, the result says which chart is short.
- **Power BI reports from MCP: time in time order.** A column or bar chart on a time dimension's column (Year, Month) sorts by it, so months read 1 to 12; other categories still sort by value, largest first.
- **OnTime schema:** `Time` is declared a time dimension (years, quarters, months), as FoodMart's is. MDX time functions such as `YTD` now work on it. The figures and the Power BI metadata are unchanged.

## 2026.10.27.2

Server `10.0.51` · modules `0.0.0.62` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.51` (unchanged). The web tools and the entry page are unchanged.

### Improved

- **Power BI reports from MCP: a tighter top row.** A card with a title no longer repeats the measure name under its value (`"header": true` keeps it). Dropdown slicers are 70 px and cards 90 px instead of 180 px, so the charts below start higher and are taller. A list slicer keeps 180 px.

### Fixed

- **Count measures show zero as 0.** Flights, Cancelled, Diverted, Late Arrivals and Distinct Tail Numbers in OnTime, and Sales Count, Customer Count, Store Sqft and Grocery Sqft in FoodMart, were formatted `#,###`, which shows zero as an empty cell; in Power BI a value axis read ".0M .2M". They are now `#,##0`. The numbers are unchanged.

## 2026.10.27.1

Server `10.0.51` · modules `0.0.0.61` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.51` (unchanged). The web tools and the entry page are unchanged.

### Improved

- **Power BI reports from MCP: a slicer no longer filters a chart of its own field.** With the Year slicer on 2025, a line chart of the on-time rate by year still shows every year, so the selection is seen in context; a chart on the whole Time hierarchy counts too. Tables, matrices and cards are still filtered. A visual's `"slicers"` option overrides this: `"filter"` lets every slicer filter it, `"ignore"` lets none. The project shows the same settings in Desktop under Format → Edit interactions.

## 2026.10.27

Server `10.0.51` · modules `0.0.0.60` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.51` (engine 9.3.0-emondrian.51). The web tools and the entry page are unchanged.

### Improved

- **Power BI reports from MCP (`make_visual`, `make_page`, `make_project`) start from better defaults.**
  - A `latest` slicer on Year selects the latest *complete* year: a year still in progress is passed over, and the result says which one (`skippedPartial`). `{"latest": true, "complete": false}` takes it anyway.
  - Cards show the whole number (7,001,619, not 7M); `"displayUnits": "auto"` gives Desktop's default back.
  - Slicers are dropdowns and show their field name once; `"style": "list"` and `"header": true` give the list and the header back.
  - Line charts use the smallest axis font, so every year label is shown in full.
- **OnTime schema:** the `KeyColumn` `type` attribute, which the server ignores, is gone, so loading OnTime logs 13 fewer warnings. The model and its numbers are unchanged.

### New

- **Horizontal bar charts.** `"type": "bar"` writes Power BI's clustered bar chart, with the same fields, sort and Top N filter as `column`.

### Fixed

- **`CASE` with no `WHEN`.** `CASE ELSE 1 END` failed with *Index 1 out of bounds for length 1*; it is now an ordinary "No function matches signature" error.

## 2026.10.26.1

Server `10.0.50` · modules `0.0.0.58` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.50` (engine 9.3.0-emondrian.50). The web tools and the entry page are unchanged.

### New

- **MCP `describe_cube`.** One call lists a cube's dimensions (time dimensions marked), hierarchies with their All and default members, levels with their level type, the row count the schema reports and an optional counted one, a sample member, and the stored and calculated measures. An agent checking a cube it has just written no longer needs access to the server's files.
- **MCP sessions see a saved schema the way XML/A sessions do.** After `save_schema` or `save_catalog`, the session that saved and every new session get the new version; sessions already open keep the version they started with until they end.
- **`save_schema` and `save_catalog` check what they saved.** They load the catalog and open a database connection, and report a failure plainly, saying the file was saved, with a hint for the common causes: a host name with an underscore, which the ClickHouse driver rejects, or a host the server cannot resolve.
- **`validate_schema` checks time dimensions.** Every level of a `TimeDimension`, including the attribute hierarchies it generates, must have a time level type (`TimeUndefined` counts), and no other dimension may have one. The server refused such a schema when loading it, without saying why; the validator now reports it with the fix.
- **MCP `make_project` can default its server address.** `-Demondrian.mcp.publicXmlaUrl=<url>` sets the XML/A URL written into a Power BI project when the agent passes no `dataSource`; without it, `dataSource` stays required.
- **The cube authoring guide** (`get_cube_authoring_guide`) covers measures, time dimensions, shared dimensions and virtual cubes, calculated members, and how MDX names members and levels.

### Fixed

- **MCP:** a tool that hit an internal Java error left the client waiting for an answer that never came; it now returns the error. Passwords in connection errors are masked.

## 2026.10.26

Server `10.0.49` · modules `0.0.0.56` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.49` (engine 9.3.0-emondrian.49). The web tools and the entry page are unchanged.

### New

- **Agent access per catalog.** `<Catalog agentAccess="none">` in `datasources.xml` (an attribute on the element) keeps a catalog away from MCP agents: `list_catalogs` leaves it out and every tool that names it refuses. `-Demondrian.mcp.agentAccess` sets the same rule for the whole server. XML/A clients are not affected.
- **`mondrian.result.evaluationLimit`.** With it set, `mondrian.result.limit` applies to the cells a `NON EMPTY` query returns, not to the size it had before the empty rows and columns were removed; the new property bounds that larger, in-memory size. Unset (the default), nothing changes.

### Fixed

- **Excel pivot filters on large levels.** A filter Excel sends as a subquery with an explicit set of members looked every member up again on each cell request, so a few thousand selected members made a query take minutes ([#6](https://github.com/eMondrian/emondrian-community/issues/6)). Filtering 6 000 tail numbers in OnTime now takes 2 s instead of 8 s, with the same numbers.
- **Cell properties.** A query asking for a cell property the server had no element for (`FONT_NAME`, `FONT_SIZE`, `ACTION_TYPE`, …, as some Excel versions do) failed with *XMLA Execute unparse results error* after it had run. All the standard cell properties are returned now, and unknown ones are ignored.
- **MCP:** the dashboard tools are listed, and answer that the Dashboard application is not available on this server; dashboards are part of eMondrian Enterprise. The synthetic-catalog tools answer that their module is not installed.

## 2026.10.22

Server `10.0.47` · modules `0.0.0.54` · web tools `1.2.0` · entry `1.3.2`

Docker image `emondrian/emondrian:10.0.47` (engine 9.3.0-emondrian.47). OLAP Client `1.2.0`; the Schema Editor and Catalog Editor stay `1.1.0`.

### New

- **Server metrics.** The server exports Prometheus metrics at `/metrics`: active users, open sessions and connections per user and catalog, queries started, finished and failed per cube and user, execution times, result sizes, engine errors by class, and the JVM's own metrics. The front door does not expose the endpoint (it carries user names); scrape it on the Docker network. The [demo repository](https://github.com/eMondrian/emondrian-demo) has a Prometheus and Grafana overlay with a ready *User activity* dashboard.
- **OLAP Client understands eMondrian's MDX.** `x IS EMPTY`, `x IN set`, `x NOT IN set`, `s MATCHES pattern`, `||` for strings, numbers like `1.` and the `BEFORE_AND_AFTER` flag no longer show as syntax errors. The server's own functions (`Cache`, `Percentile`, `Parameter`, `CurrentDateMember`, the extra VBA functions, member properties such as `.Caption`) and its forms of `StrToSet`, `StrToTuple`, `StrToMember`, `Levels` and `NonEmptyCrossJoin` are known to validation, completion and hover.

### Improved

- **OLAP Client warns before the server fails:** a comma between WITH clauses, `CALCULATED MEMBER`, an axis given as an expression, functions in DRILLTHROUGH RETURN, single quotes after `AS`, `TRUE`/`FALSE`, the `TYPED`, `CONSTRAINED` and `RECURSIVE` flags, cell properties the server cannot return, `+` on strings, `CURRENTCUBE`, `@param`, CAST types the server lacks, and a function used as a method or a property (`set.Order(…)`, `member.Children()`).

### Fixed

- **Server:** DRILLTHROUGH from an aggregate member, and `NON EMPTY` over a member's children joins the level's table (engine 9.3.0-emondrian.46).
- **Entry:** the `/dashboard/mcp` route is gone; the only MCP endpoint is `/emondrian/mcp`.

## 2026.10.21.1

Server `10.0.45` · modules `0.0.0.54` · web tools `1.1.1` · entry `1.3.1`

OLAP Client `1.1.1`; the Schema Editor and Catalog Editor stay `1.1.0`.

### Fixed

- **OLAP Client:** expanding a member in the pivot no longer hangs on "Running the query…" when the cube was chosen while the client was still starting.

## 2026.10.21

Server `10.0.45` · modules `0.0.0.54` · web tools `1.1.0` · entry `1.3.1`

Docker image `emondrian/emondrian:10.0.45`, which `latest` now points to.

### Improved

- **Power BI reports built by AI agents** cover more of what Power BI Desktop writes: slicers set to the latest month, display units on data labels, sort and several visual filters, matrices with several Rows or Columns fields (collapsed or expanded), and charts drilled down a hierarchy.
- **OLAP Client: a new pivot table.** Drill down and up from a member, expand or collapse all, and a busy state while a query runs. Columns keep their width while you scroll and can be resized; arrow keys move between cells, and a cell menu copies values or rows. The table can be downloaded as CSV.
- **Entry page:** AI agents connect over Streamable HTTP at `/emondrian/mcp` (SSE stays at `/emondrian/mcp/sse` for older clients), and the evaluation key is requested at [emondrian.com/license](https://emondrian.com/license).

### Fixed

- **Several members in the slicer:** a query with a set in its WHERE clause, such as `{[Airline].[AA], [Airline].[DL]}`, no longer returns empty axes.
- **Power BI cross-highlighting** from a chart with a visual Top N no longer fails the other visuals.
- **Entry after a partial restart:** the entry looks containers up on every request, so `/xmla`, MCP and the tools keep working after `docker compose up -d` recreates some of them.
- **OnTime sample:** On-Time Rate is empty where Flights is empty, instead of showing 100%.

## 2026.10.18

Server `10.0.44` · modules `0.0.0.52` · web tools `1.0.1` · entry `1.2.1`

Docker image `emondrian/emondrian:10.0.44`, which `latest` now points to.

### New

- **Power BI reports built by AI agents.** The MCP tools `make_project`, `make_page`, `make_visual`, `arrange_page` and `validate_report` write a Power BI project (PBIP) with a live connection to your eMondrian model, including sort, Top N, filters and slicer selections. They need a key with DAX.

### Fixed

- **Power BI matrices with subtotals** render, with the total last, filtered by a slicer to the selected columns only, in about 1 second instead of 36.
- **Ratio grand totals** in Power BI are recomputed instead of summed.
- **Measure format strings** reach Power BI, and named formats (Standard, Currency, …) are expanded.
- **Several visuals opening at once** no longer fail one of them with "Session with id … already exists".

## 2026.10.16.1

Server `10.0.43` · modules `0.0.0.50` · web tools `1.0.1` · entry `1.2.1`

### Improved

- **`get_csdl`** returns the CSDL `<Schema>` element instead of the XML/A row around it.
- **Licence errors** say what to do instead of naming a path inside the container; the file names and reasons are in `logs/mondrian.log`.
- **README:** a Licence keys section. Keep exactly one valid `.lic` file in `modules/`: the server uses the first one that validates.

## 2026.10.16

Server `10.0.43` · modules `0.0.0.49` · web tools `1.0.1` · entry `1.2.1`

### New

- **MCP tool `get_csdl`:** a cube's model as Power BI sees it (CSDL), with the field names a Power BI report has to use. Read-only; needs a key with DAX.

### Fixed

- A rare race when the MCP servlet shut down while answering a CSDL request.

## 2026.10.14

Server `10.0.43` · modules `0.0.0.48` · web tools `1.0.1` · entry `1.2.1`

### Improved

- **Web tools:** the OLAP Client, Schema Editor, Catalog Editor and entry page use navy tints for quiet text and outlines, as on emondrian.com.

## 2026.10.13

Server `10.0.43` · modules `0.0.0.48` · web tools `1.0` · entry `1.0`

### New

- **MCP over Streamable HTTP** at `/emondrian/mcp` (with or without a trailing slash). HTTP+SSE at `/emondrian/mcp/sse` stays for older clients. Same tools on both.
- **`list_catalogs` names each catalog's cubes,** so an agent writes `FROM [OnTime (attributes)]` instead of guessing.

### Fixed

- **`NON EMPTY` on an attribute-mapped level** (for example `NON EMPTY {Descendants([Time].[2025],[Time].[Month])}` on OnTime) failed on ClickHouse with Code 81.
- **MCP error bodies** no longer contain Java stack traces.

### Removed

- **MCP tools `list-cubes` and `run-mdx-query`.** Use `list_catalogs` and `execute_query`. The `emondrian.mcp.connectString` property is gone from `docker-compose.yml`.

## 2026.10.10

Server `10.0.42` · modules `0.0.0.47` · web tools `1.0` · entry `1.0` · tag `v10.0.42`

Mostly fixes, all of them found while building Power BI reports against a live cube.

### Fixed

- **`TopCount` and `BottomCount` on ClickHouse** returned every member instead of the N asked for.
- **A page with many visuals** failed on a random subset of them, differently on each refresh.
- **A slicer on a column that contains empty values** always failed.
- **A measure whose name starts with `#`** stopped Power BI from loading the model.

### New

- **Read-only MCP.** `-Demondrian.mcp.readOnly=true` leaves the tools that write schemas, register catalogs, read logs or report server properties unregistered. This is how the public demo runs.

## 2026.10.09

Server `10.0.39` · modules `0.0.0.46` · web tools `1.0` · entry `1.0`

### New

- **MCP tool `save_catalog`** registers a catalog in `datasources.xml` and writes its schema file in one call; the catalog is usable without a restart.

### Fixed

- **`run-mdx-query`** returned an object description instead of the query result.
- **Licence keys** are checked for their start date as well as their expiry.

## Earlier

Releases up to server `10.0.39` and web tools `1.0` are described in the [release notes](https://docs.emondrian.com/reference/releases).
