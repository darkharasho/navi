#!/usr/bin/env python3
"""Imports Shortest Path Forever's planner and trip logic (GPL-3.0-or-later) from one pinned commit.

Everything it writes is generated: never edit it by hand, change this script and run it again.

The road data is not upstream's (see ROAD_PAINT), and neither are a few lines of its planner (see PATCHES). Baking the road edges from it takes about a minute and needs luajit
and tar; --no-bake leaves Navi_Maps/RoadEdges.lua alone.
"""

import argparse
import base64
import re
import shutil
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

REPO = "https://github.com/cjber/shortest-path-forever"
PIN = "7f1ae769716c79d08562c2b92cdee5d31dec1212"

ENGINE = "Navi/Engine/spf"
MAPS = "Navi_Maps"

CORE = ("Objectives", "Core", "Distance", "PortalProviders", "PlanContext", "Progress")
JOURNEY = ("JourneySteps", "Hazards", "JourneySearch", "JourneyWalks", "JourneyStopArea", "JourneyBearing",
           "Journey", "AvoidTransport", "Resume")
LEFT_DATA = ("RoadEdges", "Services", "Credits")

# Thin dirt roads cover only a part of a walking cell, so upstream's share-weighted cost barely prefers them. A cell
# painted at least this much counts as road in full, and fainter paint as none.
ROAD_PAINT = 0.12
ALPHABET = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
# Desolace's roads and its cracked ground share one texture, and no threshold keeps the one without the other, so the
# paint there stays as upstream has it. (map, zone)
UPSTREAM_PAINT = (1, 1443)
ZONE_SQUARE, TILE = 64, 1600 / 3  # yards: a square of Data/ZoneCells.lua, and of one walking map cluster

# Exact replacements in upstream's code, each of which must find its text once.
PATCHES = {
    "Journey/JourneySearch.lua": (
        ("""local PROBE_BUDGET = 60 -- ms before switching from candidate costs to shared endpoint searches
""",
         """local PROBE_BUDGET = 60 -- ms before switching from candidate costs to shared endpoint searches
local PROBE_SHARE = 3 -- times as long as the shared searches that later probes may take
"""),
        ("""\t\t\t\tlocal lower = ns.Path.LowerBound(batch.point.map, batch.point, target)
\t\t\t\tcost = math.max(lower, radius, bakedBound(batch, target))
""",
         """\t\t\t\tlocal lower = ns.Path.LowerBound(batch.point.map, batch.point, target)
\t\t\t\tcost = math.max(lower, radius, bakedBound(batch, target), batch.asked and batch.asked[i] or 0)
"""),
        ("""\tlocal consider, request, startLandmarks
""",
         """\t-- The walks a plan waits for are bounded by the way over the frontier straight on to them, which is far more than
\t-- its radius where the frontier has only hillsides near you left. batch.asked holds those bounds by target.
\tlocal function ask(planned)
\t\tfor _, leg in ipairs(planned and planned.pendingWalks or {}) do
\t\t\tlocal batch = leg.from.kind == "start" and startBatch or leg.to.kind == "goal" and goalBatch or nil
\t\t\tlocal target = batch and (batch.reverse and leg.from or leg.to)
\t\t\tfor i, point in ipairs(batch and batch.targets or {}) do
\t\t\t\tif SamePlace(point, target) then
\t\t\t\t\tbatch.asked = batch.asked or {}
\t\t\t\t\tbatch.asked[i] = batch.asked[i] or 0
\t\t\t\tend
\t\t\tend
\t\tend
\tend
\tlocal function bounds(batch)
\t\tlocal job = batch.job
\t\tfor i, yards in pairs(batch.asked or {}) do
\t\t\tif batch.costs[i] == nil and job and job.Bound and not job.done then
\t\t\t\tbatch.asked[i] = math.max(yards, job.Bound(i))
\t\t\tend
\t\tend
\tend
\tlocal consider, request, startLandmarks
"""),
        ("""\t\tslices, lastRevision = 0, revision
\t\tstartCosts, goalCosts = walks(startBatch), walks(goalBatch)
""",
         """\t\tslices, lastRevision = 0, revision
\t\tbounds(startBatch)
\t\tbounds(goalBatch)
\t\tif stale() then
\t\t\treturn
\t\tend
\t\tstartCosts, goalCosts = walks(startBatch), walks(goalBatch)
"""),
        ("""\t\tlocal planned = previewed and preview or best()
\t\tpreview = nil
""",
         """\t\tlocal planned = previewed and preview or best()
\t\task(planned)
\t\tpreview = nil
"""),
        ("""\t\tif #probes > 0 and probeCPU < PROBE_BUDGET then
""",
         """\t\t-- Roads and hills send a shared search over half a continent for one place the plan waits for, which a walk
\t\t-- searched on its own heads for: the probes may take PROBE_SHARE times as long as those have.
\t\tlocal shared = (startBatch.job and startBatch.job.cpu or 0) + (goalBatch.job and goalBatch.job.cpu or 0)
\t\t-- What the plans between them take counts with them: past a goal behind walls each leaves the next a wider choice.
\t\tlocal later = probeCPU + (search.plans or 0) + job.cpu < PROBE_BUDGET + PROBE_SHARE * shared
\t\tif #probes > 0 and (probeCPU < PROBE_BUDGET or later) then
"""),
        ("""\t\t\t\t\tprobeCPU = probeCPU + finished.cpu
\t\t\t\t\tleft = left - 1
\t\t\t\t\tif left == 0 then
""",
         """\t\t\t\t\tprobeCPU = probeCPU + finished.cpu
\t\t\t\t\tleft = left - 1
\t\t\t\t\tlocal over = cost == nil and batch.probes and batch.probes[probe.index] == false
\t\t\t\t\tif cost and bound and leg.yards then
\t\t\t\t\t\t-- time it would have waited for a ride is not lost by walking longer
\t\t\t\t\t\tlocal late = (cost - leg.yards) / lastRunSpeed * 1000
\t\t\t\t\t\tfor _, later in ipairs(planned.legs) do
\t\t\t\t\t\t\tlate = late - (later.wait or 0)
\t\t\t\t\t\tend
\t\t\t\t\t\tover = (planned.charged or planned.arrive) + late >= bound
\t\t\t\t\tend
\t\t\t\t\tif left > 0 and over then
\t\t\t\t\t\t-- a journey with a walk nobody can take, or that takes longer than one that is known, needs no other
\t\t\t\t\t\t-- walk of it measured
\t\t\t\t\t\tleft = 0
\t\t\t\t\t\tfor other, stop in pairs(beside) do
\t\t\t\t\t\t\tif other ~= finished then
\t\t\t\t\t\t\t\tns.Path.Cancel(other)
\t\t\t\t\t\t\t\tprobeJobs[other] = nil
\t\t\t\t\t\t\t\tprobeCPU = probeCPU + other.cpu
\t\t\t\t\t\t\t\tstop()
\t\t\t\t\t\t\tend
\t\t\t\t\t\tend
\t\t\t\t\tend
\t\t\t\t\tif left == 0 then
"""),
        ("""\t\t\tlocal left = #probes
\t\t\tfor _, probe in ipairs(probes) do
\t\t\t\tlocal leg, batch = probe.leg, probe.batch
""",
         """\t\t\tlocal left, beside = #probes, {}
\t\t\tfor _, probe in ipairs(probes) do
\t\t\t\tlocal leg, batch = probe.leg, probe.batch
"""),
        ("""\t\t\t\tlocal probeJob = ns.Path.FindCost(leg.from.map, leg.from, leg.to, answer, waterCost, hazards)
\t\t\t\tprobeJobs[probeJob], probeJob.onError = true, Search.JobFailed
\t\t\t\tif direct then
""",
         """\t\t\t\tlocal probeJob = ns.Path.FindCost(leg.from.map, leg.from, leg.to, answer, waterCost, hazards)
\t\t\t\tprobeJobs[probeJob], probeJob.onError = true, Search.JobFailed
\t\t\t\tbeside[probeJob] = function()
\t\t\t\t\tpendingProbes[batch][probe.index] = nil
\t\t\t\tend
\t\t\t\tif direct then
"""),
        ("""\t\tif not stale() then
\t\t\tstartLandmarks()
\t\tend
\t\tconsidering = nil
""",
         """\t\tif not stale() then
\t\t\tstartLandmarks()
\t\t\tsearch.plans = (search.plans or 0) + job.cpu
\t\tend
\t\tconsidering = nil
"""),
        ("""-- Compare against this route's own measured legs, at the same departure time as the challenger.
-- Reusing an earlier arrival would make the first offered route unfairly hard to replace.
local function EstimateKept(now)
""",
         """-- Whether a walk could not be found. Where there is no walking map, as by the Deeprun Tram, that is no fault of the plan,
-- and the walk is as long as it was planned; but one planned before its map was loaded is to be planned again.
local function Broken(leg)
\treturn leg.walkError and (leg.walkError ~= "nodata" or ns.Path.HasData(leg.from.map))
end

-- Compare against this route's own measured legs, at the same departure time as the challenger.
-- Reusing an earlier arrival would make the first offered route unfairly hard to replace.
local function EstimateKept(now)
"""),
        ("""\t\tif leg.walkError then
\t\t\treturn nil
\t\tend
""",
         """\t\tif Broken(leg) then
\t\t\treturn nil
\t\tend
"""),
        ("""\t\tif leg.walkError then
\t\t\tvalid = false
\t\tend
""",
         """\t\tif Broken(leg) then
\t\t\tvalid = false
\t\tend
"""),
        ("""---@param planned SPFPlan?
local function Commit(planned)
""",
         """-- A route that takes the place of the one you walk leaves the line as it is from you to HOLD yards on, and goes over
-- to its own where the two next meet, if it runs beside the old one within BESIDE yards until there.
local HOLD, BESIDE, MEET, FURTHEST = 40, 8, 1, 120

---@return SPFWalkPoint
local function Between(a, b, t)
\tlocal az, bz = a.z or a.ground, b.z or b.ground
\treturn {
\t\tmap = a.map,
\t\tx = a.x + (b.x - a.x) * t,
\t\ty = a.y + (b.y - a.y) * t,
\t\tz = az and bz and az + (bz - az) * t or az or bz,
\t\tdepth = a.depth and b.depth,
\t}
end

---@param planned SPFPlan
local function HoldLine(planned)
\tlocal was, leg, here = followed and followed.legs[progress.index], planned.legs[1], Here()
\tif not (here and was and leg and was.mode == "walk" and leg.mode == "walk" and was.measured and leg.measured) then
\t\treturn
\tend
\tlocal old, new = was.walkPoints, leg.walkPoints
\tif old == new then
\t\treturn
\tend
\tlocal found, along = ns.OnWalk(old, here)
\tif not found then
\t\treturn
\tend
\t-- as much of the new line as can matter, as each look goes over all of it
\tlocal head, long = { new[1] }, 0
\tfor i = 2, #new do
\t\tlocal a, b = new[i - 1], new[i]
\t\thead[i], long = b, long + math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
\t\tif long > 2 * FURTHEST then
\t\t\tbreak
\t\tend
\tend
\tlocal a, gone, last = Between(old[found - 1], old[found], along), 0, math.huge
\tlocal line = { a }
\tfor i = found, #old do
\t\tlocal b = old[i]
\t\tif old[i - 1].jump then -- which is not cut in two
\t\t\treturn
\t\tend
\t\tlocal yards = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
\t\tlocal steps = math.max(1, math.ceil(yards / 4))
\t\tfor step = 1, steps do
\t\t\tlocal p = Between(a, b, step / steps)
\t\t\tlocal at, _, left, _, gap = ns.OnWalk(head, p, BESIDE)
\t\t\tif not at or left > last + 1 then
\t\t\t\treturn
\t\t\tend
\t\t\tgone, last = gone + yards / steps, left
\t\t\tif gap <= MEET and (gone >= HOLD or i == #old and step == steps) then
\t\t\t\tif new[at - 1].jump then
\t\t\t\t\treturn
\t\t\t\tend
\t\t\t\tif p.x ~= new[at].x or p.y ~= new[at].y then
\t\t\t\t\tline[#line + 1] = p
\t\t\t\tend
\t\t\t\tfor j = at, #new do
\t\t\t\t\tline[#line + 1] = new[j]
\t\t\t\tend
\t\t\t\tfor key, value in pairs(new) do
\t\t\t\t\tif type(key) ~= "number" then
\t\t\t\t\t\tline[key] = value
\t\t\t\t\tend
\t\t\t\tend
\t\t\t\tlocal entry = Walks.Measured(leg)
\t\t\t\tif entry then
\t\t\t\t\tentry.points = line
\t\t\t\tend
\t\t\t\tleg.walkPoints = line
\t\t\t\treturn
\t\t\tend
\t\t\tif gone > FURTHEST then
\t\t\t\treturn
\t\t\tend
\t\tend
\t\tline[#line + 1], a = b, b
\tend
end

-- Whether a plan that has to replace the route leads the same way as the walk you are on, for no fewer yards worth it.
---@param planned SPFPlan
local function SameWalk(planned, here)
\tlocal was, leg = followed.legs[progress.index], planned.legs[1]
\tif not (here and was and leg and was.mode == "walk" and leg.mode == "walk" and was.measured and leg.yards) then
\t\treturn false
\tend
\tlocal left = Remaining(was, here, was.walkCost or was.yards)
\treturn left ~= nil and left - leg.yards <= math.max(30, 0.1 * left)
end

---@param planned SPFPlan?
local function Commit(planned)
\tif planned and followed and followed ~= planned then
\t\tHoldLine(planned)
\tend
"""),
        ("""\tif search.replace then
\t\tkeep = false
\tend
\tif not keep and followed and (Uni""",
         """\tif search.replace then
\t\tkeep = false
\tend
\t-- A zone's border crossed or a floor made sure of has the walk searched again, but only a changed setting moves the
\t-- line under you.
\tif same and not search.setting and SameWalk(planned, Here()) then
\t\tkeep = true
\tend
\tif not keep and followed and (Uni"""),
        ("""---@param replace boolean? the followed route is no longer valid
local function RefreshCosts(forced, replace)
\tCancelPaths()
\tpairProbes = {}
\tsearch = { initial = not followed, forced = forced, replace = replace or (search and search.replace) }
""",
         """---@param replace boolean? the followed route is no longer valid
---@param setting boolean? the travel policy changed
local function RefreshCosts(forced, replace, setting)
\tCancelPaths()
\tpairProbes = {}
\tsetting = setting or search and search.setting
\tsearch = { initial = not followed, forced = forced, replace = replace or (search and search.replace) }
\tsearch.setting = setting
"""),
        ("""\t\t\tRefreshCosts(true, replace)
\t\t\treturn true
""",
         """\t\t\tRefreshCosts(true, replace, changed)
\t\t\treturn true
"""),
    ),
    "Routing/PathJobs.lua": (
        ("""Path.work = { frames = 0, cpu = 0 }
""",
         """Path.work = { frames = 0, cpu = 0, longest = 0 }
"""),
        ("""\t\tjob.frames = job.frames + 1
\t\tjob.cpu = job.cpu + clock() - t0
""",
         """\t\tjob.frames = job.frames + 1
\t\tlocal took = clock() - t0
\t\tjob.cpu = job.cpu + took
\t\t-- the longest turn a job took, for Core.lua's report
\t\tif took > Path.work.longest then
\t\t\tPath.work.longest = took
\t\t\tPath.work.kind = job.notify and "answer"
\t\t\t\tor job.plain and "plan"
\t\t\t\tor job.decode and "decode"
\t\t\t\tor job.targets and "walks"
\t\t\t\tor job.costOnly and "cost"
\t\t\t\tor job.coarse and "sketch"
\t\t\t\tor "line"
\t\tend
"""),
    ),
    "Routing/Savings.lua": (
        ("""-- Explain when charging for yards in the goal zone makes a ride win over the direct walk.
""",
         """-- The flights, boats, trams and teleports of a plan: each is one more thing to find, wait for and get off.
---@param plan SPFPlan
---@return number
local function Rides(plan)
\tlocal rides = 0
\tfor _, leg in ipairs(plan.legs) do
\t\tif leg.mode ~= "walk" and leg.mode ~= "passage" and leg.mode ~= "lift" then
\t\t\trides = rides + 1
\t\tend
\tend
\treturn rides
end

---@param plan SPFPlan
---@return number ms on foot
local function OnFoot(plan)
\tlocal walking = 0
\tfor _, leg in ipairs(plan.legs) do
\t\tif leg.mode == "walk" then
\t\t\twalking = walking + leg.arrive - leg.depart
\t\tend
\tend
\treturn walking
end

-- A flight the whole way is less to do than a tram and then a flight, so it is taken unless the rest saves `minimum`.
-- Half of that is the most it may add on foot.
---@param planned SPFPlan?
---@param minimum number ms
---@param search fun(cutoff: number, maxWalking: number): SPFPlan?
---@return SPFPlan?
function Savings.PreferSimple(planned, minimum, search)
\tif not planned or Rides(planned) < 2 then
\t\treturn nil
\tend
\tlocal simple = search(planned.arrive + minimum, OnFoot(planned) + minimum / 2)
\tif not simple or Rides(simple) >= Rides(planned) then
\t\treturn nil
\tend
\tsimple.preferred = true
\t-- The quicker way still needs to settle before committing to the preference.
\tsimple.needsStart = simple.needsStart or planned.needsStart
\tsimple.needsGoal = simple.needsGoal or planned.needsGoal
\tfor _, pending in ipairs(planned.pendingWalks) do
\t\tsimple.pendingWalks[#simple.pendingWalks + 1] = pending
\tend
\treturn simple
end

-- Explain when charging for yards in the goal zone makes a ride win over the direct walk.
"""),
    ),
    "Routing/Planner.lua": (
        ("""\tlocal function Search(withoutHearth, withoutTeleports, cutoff, ridden, assumeKnown, ownLabels, maxWalking)
""",
         """\tlocal flightsOnly = false -- leaves out trams, boats and zeppelins (Savings.PreferSimple); a lift is part of a walk
\tlocal function Search(withoutHearth, withoutTeleports, cutoff, ridden, assumeKnown, ownLabels, maxWalking)
"""),
        ("""\t\t\t\t\tif walked and edge.mode == "walk" and not edge.transfer then
""",
         """\t\t\t\t\tif flightsOnly and edge.route and edge.mode ~= "lift" then
\t\t\t\t\t\tcanLeave = false
\t\t\t\t\tend
\t\t\t\t\tif walked and edge.mode == "walk" and not edge.transfer then
"""),
        ("""\tif next(taxis) and (options.flightAllowance or 0) > 0 then
""",
         """\tif next(taxis) and ns.Convenience and ns.Convenience() > 0 then
\t\tlocal simple = ns.Savings.PreferSimple(planned, ns.Convenience(), function(cutoff, maxWalking)
\t\t\tflightsOnly = true
\t\t\tlocal found = Search(true, true, cutoff, false, false, false, maxWalking)
\t\t\tflightsOnly = false
\t\t\treturn found
\t\tend)
\t\tif simple then
\t\t\treturn simple
\t\tend
\tend
\tif next(taxis) and (options.flightAllowance or 0) > 0 then
"""),
        ("""local LONG_WALK, RIDE_MARGIN = 600000, 1.1
""", """local LONG_WALK, RIDE_MARGIN = 600000, 1.1
-- The most arrivals the search for that ride weighs before the walk stands. A walk of twenty minutes needs 2,000 at the
-- most, one of three quarters of an hour 20,000: every ride that is shorter counts, and every order to take them in.
local RIDDEN_MOST = 4000
"""),
        ("""\t\t\tif scoreCutoff and labels.key[current] >= scoreCutoff then
\t\t\t\treturn nil
\t\t\tend
""",
         """\t\t\tif scoreCutoff and labels.key[current] >= scoreCutoff then
\t\t\t\treturn nil
\t\t\tend
\t\t\tif ridden and labelCount > (options.feasibleOnly and RIDDEN_MOST / 4 or RIDDEN_MOST) then
\t\t\t\treturn nil
\t\t\tend
"""),
    ),
    # Buried.lua takes the ground under a city out of a grid by its value, which floors had not to be asked for before.
    "Routing/Floor.lua": (
        ("""\twhile node and at[node + 1] == lc do
\t\tout[#out + 1] = { k = k, node = node, z = z[node + 1], gx = gx, gy = gy }
""", """\twhile node and at[node + 1] == lc do
\t\tif val[node + 1] ~= 0 then
\t\t\tout[#out + 1] = { k = k, node = node, z = z[node + 1], gx = gx, gy = gy }
\t\tend
"""),
    ),
    "Routing/PathGrid.lua": (
        ("""-- takes the least of the same cost among all surfaces.
local function snap(st, k, lc, x, y, h)
""", """-- takes the least of the same cost among all surfaces.
local function nearest(st, k, lc, x, y, h)
"""),
        ("""\treturn best or any
end

-- Global grid helpers""", """\treturn best or any
end

-- A point without a height whose own cell has no floor, as a ledge too small to be mapped, took whatever is walked
-- nearest to it: the foot of its cliff rather than the top. It takes the nearest about level with the ground at the
-- point instead. A floor lying under the ground, as in a cave, is kept: the ground over it says nothing.
local function snap(st, k, lc, x, y, h)
\tlocal node = nearest(st, k, lc, x, y, h)
\tlocal at = st.at[k]
\tif h ~= nil or not node or not ns.GroundHeight or standing(st, k, lc) or at and at[-(lc + 1)] then
\t\treturn node
\tend
\tlocal level, z = ns.GroundHeight(st.map, x, y), st.z[k][node + 1]
\tif not level or abs(z - level) <= ZTOL then
\t\treturn node
\tend
\tlocal sx, sy = spot(st, k, node)
\tlocal over = ns.GroundHeight(st.map, st.x0 + sx * st.cs, st.y0 + sy * st.cs)
\tif not over or abs(z - over) > 2 * ZTOL then
\t\treturn node
\tend
\treturn nearest(st, k, lc, x, y, level)
end

-- Global grid helpers"""),
        ("""\t\treturn node and at[node + 1] == lc and node or nil
""", """\t\treturn node and at[node + 1] == lc and val[node + 1] ~= 0 and node or nil
"""),
        ("""\t\tif not gap or abs(z[node + 1] - h) < gap then
""", """\t\tif val[node + 1] ~= 0 and (not gap or abs(z[node + 1] - h) < gap) then
"""),
        ("""\t\tif not val then
\t\t\treturn false
\t\tend
\t\ttrim(st, size)
""", """\t\tif not val then
\t\t\treturn false
\t\tend
\t\tif ns.Buried then
\t\t\tst.buried[k] = ns.Buried(st.map, k, val)
\t\tend
\t\ttrim(st, size)
"""),
        ("""\t\t\tceiling = {},
\t\t\tterrain = {},""", """\t\t\tceiling = {},
\t\t\tburied = {}, -- [k] = true where a city's ground was taken out of the grid (Buried.lua)
\t\t\tterrain = {},"""),
        ("""\tif h == nil then
\t\treturn val[lc + 1] ~= 0 and lc or nil, 0
\tend
""", """\tif h == nil then
\t\tlocal node = val[lc + 1] ~= 0 and lc or nil
\t\tif not node and st.buried[k] then -- the street over it is a floor
\t\t\tlocal at = st.at[k]
\t\t\tnode = at[-(lc + 1)]
\t\t\twhile node and val[node + 1] == 0 do
\t\t\t\tnode = at[node + 2] == lc and node + 1 or nil
\t\t\tend
\t\tend
\t\treturn node, 0
\tend
"""),
        ("""\t\twhile node do
\t\t\tlocal sx, sy, off = spot(st, k, node)
\t\t\twalled = walled or off
\t\t\tlocal gap = abs(z[node + 1] - h)
\t\t\tlocal cost = sqrt((sx - px) ^ 2 + (sy - py) ^ 2) * st.cs + 2 * gap
\t\t\tif not bestCost or cost < bestCost then
""", """\t\twhile node do
\t\t\tlocal sx, sy, off = spot(st, k, node)
\t\t\twalled = walled or off
\t\t\tlocal gap = abs(z[node + 1] - h)
\t\t\tlocal cost = sqrt((sx - px) ^ 2 + (sy - py) ^ 2) * st.cs + 2 * gap
\t\t\tif val[node + 1] ~= 0 and (not bestCost or cost < bestCost) then
"""),
        # With roads preferred a pull is held near the road rather than to the walk's share of painted cells, which
        # refuses almost every straight line along a stair-stepped road and leaves the walk weaving from cell to cell.
        ("""\tlocal function clear(a, b)
\t\tslice() -- a long walk measures many segments; each is one sight, and a sight may already slice to decode
""", """\t-- Entry i stands on a road.
\tlocal function paved(i)
\t\treturn PR[i] == (PR[i - 1] or 0)
\tend
\t-- A straight line between two entries that passes every road point of the walk between them closely, and can be
\t-- walked. A node off its cell's centre is traced from where it stands.
\tlocal function held(a, b, p, q)
\t\tlocal most = P.near
\t\tlocal dx, dy = X[b] - X[a], Y[b] - Y[a]
\t\tlocal long = dx * dx + dy * dy
\t\tfor j = a + 1, b - 1 do
\t\t\tif paved(at[j]) then
\t\t\t\tlocal t = long > 0 and max(0, min(1, ((X[j] - X[a]) * dx + (Y[j] - Y[a]) * dy) / long)) or 0
\t\t\t\tif (X[j] - X[a] - t * dx) ^ 2 + (Y[j] - Y[a] - t * dy) ^ 2 > most * most + 1e-9 then
\t\t\t\t\treturn false
\t\t\t\tend
\t\t\tend
\t\tend
\t\tlocal water, limit = PW[q] - PW[p] > 0, factor and peak(P, factor, p, q, 1)
\t\tif off(p) or off(q) then
\t\t\tlocal k, node = toward(st, P, PK[p], PN[p], X[a], Y[a], X[b], Y[b], water, limit, nil, false, PK[q], PN[q], false,
\t\t\t\ttrue)
\t\t\treturn k == PK[q] and node == PN[q]
\t\tend
\t\treturn sight(st, P, p, q, water, false, limit, PT[q] - PT[p])
\tend
\tlocal function sees(a, b)
\t\tslice() -- a long walk measures many segments; each is one sight, and a sight may already slice to decode
"""),
        ("""\t\telseif off(p) or off(q) then
\t\t\treturn false
""", """\t\telseif PR then
\t\t\treturn held(a, b, p, q)
\t\telseif off(p) or off(q) then
\t\t\treturn false
"""),
        ("""-- RoadEdges.lua's edge ratios for cluster k: a default run is "=" and its length in two base64 symbols, any other
-- edge is four symbols (preference and real ratio for walking, then for water walking). A ratio q is
-- 1 + q / 63 * (limit - 1), where limit is the factor the set was baked at.
local function decodeRoadEdges(st, k, strong)
\tlocal baked, limit = ns.RoadEdges, OFFROAD
\tif strong then
\t\tbaked, limit = ns.RoadEdgesStrong, ROAD_MAX
\tend
\tlocal list = baked and baked[st.map]
\tlocal s = list and list[k + 1]
\tlocal ratios, e = {}, 0
\tif not s then
\t\treturn ratios
\tend
\tlocal choice, real = defaultRatios(strong)
\tlocal pos = 1
\twhile pos <= #s do
\t\tif byte(s, pos) == 61 then -- "="
\t\t\tlocal n = num(s, pos + 1, 2)
\t\t\tpos = pos + 3
\t\t\tfor _ = 1, n do
\t\t\t\te = e + 1
\t\t\t\tratios[e * 4 - 3], ratios[e * 4 - 2] = choice, real
\t\t\t\tratios[e * 4 - 1], ratios[e * 4] = choice, real
\t\t\tend
\t\telse
\t\t\tlocal a, b, c, d = B64[byte(s, pos)], B64[byte(s, pos + 1)], B64[byte(s, pos + 2)], B64[byte(s, pos + 3)]
\t\t\tpos = pos + 4
\t\t\te = e + 1
\t\t\tratios[e * 4 - 3] = 1 + a / 63 * (limit - 1)
\t\t\tratios[e * 4 - 2] = 1 + b / 63 * (limit - 1)
\t\t\tratios[e * 4 - 1] = 1 + c / 63 * (limit - 1)
\t\t\tratios[e * 4] = 1 + d / 63 * (limit - 1)
\t\tend
\tend
\treturn ratios
end

""",
         """-- RoadEdges.lua's edge ratios for cluster k, as a string of four symbols an edge, read where they are needed: preference
-- and real ratio for walking, then for water walking. The preference takes in how steep the ground is (Climb.lua): a
-- symbol q up to 55 is RATIO_MAX ^ (q / 55), and q over 55 says that the way goes up what nobody can climb, q - 55 times,
-- and is read as that number below nothing. "=" is what an edge without ratios reads.
local RATIO_MAX = 32
local RATIO = {}
for symbol, q in pairs(B64) do
\tRATIO[symbol] = q > 55 and 55 - q or RATIO_MAX ^ (q / 55)
end
local function roadEdgeSymbols(st, k, strong)
\tlocal baked = strong and ns.RoadEdgesStrong or ns.RoadEdges
\tlocal s = baked and baked[st.map] and baked[st.map][k + 1]
\treturn s and C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), Enum.CompressionMethod.Zlib) or ""
end

"""),
        ("""data = { ratios = decodeRoadEdges(st, k, strong), at = {}, byId = {} }""",
         """data = { ratios = roadEdgeSymbols(st, k, strong), at = {}, byId = {} }"""),
        ("""charge(st, k, arrayBytes(#data.ratios) + arrayBytes(#data.at))""",
         """charge(st, k, #data.ratios + arrayBytes(#data.at))"""),
        ("""\t\tlocal v = into[e * 3 - 2]
\t\tlocal out = adjacent(st, v)
""",
         """\t\tlocal v = into[e * 3 - 2]
\t\tslice()
\t\tlocal out = adjacent(st, v)
"""),
        ("""local function slice()
\tif not quiet and deadline < huge and clock() > deadline then
""",
         """-- early: milliseconds of its share a job wants for what comes next
local function slice(early)
\tif not quiet and deadline < huge and clock() > deadline - (early or 0) then
"""),
        ("""\tlocal adj = adjacent(st, id)
\tlocal base = data.at""",
         """\tops = ops + 4 -- reading them is the work of several expansions
\tlocal adj = adjacent(st, id)
\tlocal base = data.at"""),
        ("""\tfor e = 1, #adj / 3 do
\t\tlocal j = (base + e) * 4
\t\tr[e * 4 - 3] = data.ratios[j - 3] or choice
\t\tr[e * 4 - 2] = data.ratios[j - 2] or real
\t\tr[e * 4 - 1] = data.ratios[j - 1] or choice
\t\tr[e * 4] = data.ratios[j] or real
\tend
""",
         """\tfor e = 1, #adj / 3 do
\t\tlocal j = (base + e) * 4
\t\tlocal wet, wetReal, dry, dryReal = byte(data.ratios, j - 3, j)
\t\tr[e * 4 - 3], r[e * 4 - 2] = RATIO[wet] or choice, RATIO[wetReal] or real
\t\tr[e * 4 - 1], r[e * 4] = RATIO[dry] or choice, RATIO[dryReal] or real
\tend
"""),
        ("""-- What an edge without baked ratios reads. A strong edge without them has nothing cheaper than the 1.5 walk.
---@return number|false choice, number|false real
local function defaultRatios(strong)
\tif strong then
\t\treturn false, false
\tend
\treturn OFFROAD, 1
end""",
         """-- What an edge without baked ratios reads: flat ground, and with roads preferred no road on it.
---@return number choice, number real
local function defaultRatios(strong)
\treturn strong and ROAD_MAX or 1, 1
end"""),
        ("""-- swimming, then with water walking. With strong set, the walks chosen at ROAD_MAX, and false for an edge whose 1.5
-- walk serves there too.
""",
         """-- swimming, then with water walking. With strong set, the walks chosen with roads preferred, else without.
"""),
        ("""\tROAD_MAX = ROAD_MAX,
""",
         """\tROAD_MAX = ROAD_MAX,
\tRATIO_MAX = RATIO_MAX,
\tDIRECTION = DIRECTION,
"""),
        ("""\t-- Nodes are reached in order, so best[b] already holds""",
         """\t-- Nor may it go up what nobody can climb, which the walk goes round.
\tlocal function clear(a, b)
\t\treturn sees(a, b) and not (P.refuses and P.refuses(X[a], Y[a], PZ[at[a] or 1], X[b], Y[b], PZ[at[b] or n]))
\tend
\t-- Nodes are reached in order, so best[b] already holds"""),
        ("""\t\t\tlocal d = best[a] + sqrt((X[a] - X[b]) ^ 2 + (Y[a] - Y[b]) ^ 2)
\t\t\tif d < best[b] - 1e-9 then""",
         """\t\t\tlocal straight = sqrt((X[a] - X[b]) ^ 2 + (Y[a] - Y[b]) ^ 2)
\t\t\tif straight > FARTHEST and b > a + 1 then
\t\t\t\tbreak
\t\t\tend
\t\t\tlocal d = best[a] + straight
\t\t\tif d < best[b] - 1e-9 then"""),
        ("""local REFUSALS = 2
""",
         """local REFUSALS = 2
-- Cells one straight segment may be long. Each entry is checked along the whole segment to it, so across open sea, where
-- nothing is ever out of sight, a line of 3,000 yards took minutes, and no other search of the trip went on meanwhile.
local FARTHEST = 64
"""),
        ("""local GRAPH_DIAGONAL = sqrt(2)
""",
         """local GRAPH_DIAGONAL = sqrt(2)
local ordinals = {} -- which of its entrance's edges each one read last is, where only those into one cluster are
"""),
        ("""\t\t\tout[used + 1], out[used + 2], out[used + 3] = destCluster * 4096 + target, walk + swim, walk
\t\t\tused = used + 3
""",
         """\t\t\tout[used + 1], out[used + 2], out[used + 3] = destCluster * 4096 + target, walk + swim, walk
\t\t\tused = used + 3
\t\t\tif wanted then
\t\t\t\tordinals[used / 3] = e + 1
\t\t\tend
"""),
        ("""\t\t\t\t\t\tlocal count = degree * 3
\t\t\t\t\t\tif type(out) ~= "table" then
""",
         """\t\t\t\t\t\tlocal count = degree * 3
\t\t\t\t\t\tlocal whole = type(out) == "table"
\t\t\t\t\t\tif not whole then
"""),
        ("""\t\t\t\t\t\t\t\tif not list then
\t\t\t\t\t\t\t\t\tlist = {}
\t\t\t\t\t\t\t\t\tinto[target] = list
\t\t\t\t\t\t\t\tend
\t\t\t\t\t\t\t\tlocal at = #list
""",
         """\t\t\t\t\t\t\t\tif not list then
\t\t\t\t\t\t\t\t\tlist = { ordinals = {} }
\t\t\t\t\t\t\t\t\tinto[target] = list
\t\t\t\t\t\t\t\tend
\t\t\t\t\t\t\t\tlocal at = #list
\t\t\t\t\t\t\t\tlist.ordinals[at / 3 + 1] = whole and (i + 2) / 3 or ordinals[(i + 2) / 3]
"""),
        ("""\t\tbytes = bytes + 64 + #list * 16
\tend
\tcharge(st, k, bytes)
""",
         """\t\tbytes = bytes + 128 + #list * 22
\tend
\tcharge(st, k, bytes)
"""),
        ("""local function roadEdges(st, id, strong)
\tlocal k = floor(id / 4096)
""",
         """local function roadRatios(st, k, strong)
"""),
        ("""\t\t\tcharge(st, k, #data.ratios + arrayBytes(#data.at))
\t\tend
\tend
\tlocal cached""",
         """\t\t\tcharge(st, k, #data.ratios + arrayBytes(#data.at))
\t\tend
\tend
\treturn data
end

local function roadEdges(st, id, strong)
\tlocal k = floor(id / 4096)
\tlocal cache, data = strong and st.roadStrong or st.roadEdges, roadRatios(st, k, strong)
\tlocal cached"""),
        ("""\tlocal into = preceding(st, id)
\tlocal r = {}
\tlocal choice, real = defaultRatios(strong)
\tfor e = 1, #into / 3 do
""",
         """\tlocal into = preceding(st, id)
\tlocal r = {}
\tlocal choice, real = defaultRatios(strong)
\tif into.ordinals then
\t\t-- read once by each search that comes here, so they are not kept
\t\tops = ops + 2
\t\tfor e = 1, #into / 3 do
\t\t\tlocal v = into[e * 3 - 2]
\t\t\tlocal from = roadRatios(st, floor(v / 4096), strong)
\t\t\tlocal j = ((from.at[v % 4096 + 1] or 0) + into.ordinals[e]) * 4
\t\t\tlocal wet, wetReal, dry, dryReal = byte(from.ratios, j - 3, j)
\t\t\tr[e * 4 - 3], r[e * 4 - 2] = RATIO[wet] or choice, RATIO[wetReal] or real
\t\t\tr[e * 4 - 1], r[e * 4] = RATIO[dry] or choice, RATIO[dryReal] or real
\t\tend
\t\treturn r
\tend
\tfor e = 1, #into / 3 do
"""),
    ),
    "Routing/Path.lua": (
        ("""\t\t\t\t\t\twhile n and at[n + 1] == c do
\t\t\t\t\t\t\tcandidates[#candidates + 1] = { n = n, r = r, wet = val[n + 1] == 2 }
""", """\t\t\t\t\t\twhile n and at[n + 1] == c do
\t\t\t\t\t\t\tif val[n + 1] ~= 0 then
\t\t\t\t\t\t\t\tcandidates[#candidates + 1] = { n = n, r = r, wet = val[n + 1] == 2 }
\t\t\t\t\t\t\tend
"""),
        ("""\t\t-- Every edge adds a nonnegative cost. This also rejects most back edges before testing their terrain.
\t\tif previous and previous <= gu then
""", """\t\t-- Every edge adds a nonnegative cost. This also rejects most back edges before testing their terrain.
\t\t-- What has no value is buried ground.
\t\tif previous and previous <= gu or val[i] == 0 then
"""),
        # A drop costs only its yards, so a walk jumps off a bridge to save a few steps. A high one costs FALL_PRICE more,
        # inside a cluster here and between entrances in run.
        ("""local RETRIES = 8 -- other cells""", """-- A drop of 8 yd or more (heights are in steps of 2) costs FALL_PRICE yards more than it is long, on whatever ground.
-- No drop is as high as NO_FALL: such a link is a teleport.
local FALL, NO_FALL, FALL_PRICE = 7.5, 20, 75
-- A cell's own surface is the one at its middle: over water, a deck kept above that only reaches into the cell. Stepping
-- between the bank and such a cell cuts the corner of the bridge, so of two ways as long the other is taken.
local CORNER = 1.0005
local RETRIES = 8 -- other cells"""),
        ("""\t\t\t\tchoice = choice * f
\t\t\tend
\t\tend
\t\tlocal gv = gu + choice
""", """\t\t\t\tchoice = choice * f
\t\t\tend
\t\tend
\t\tif climb then
\t\t\tchoice = choice * ns.Climb.Ground(climb, entered)
\t\t\tif length then
\t\t\t\tlocal a, b = u, v
\t\t\t\tif reverse then
\t\t\t\t\ta, b = v, u
\t\t\t\tend
\t\t\t\tlocal ca, cb = a < N and a or at[a + 1], b < N and b or at[b + 1]
\t\t\t\tlocal dy = cb % C - ca % C
\t\t\t\tlocal d = DIRECTION[((cb - ca - dy) / C + 1) * 3 + dy + 1]
\t\t\t\tif d then
\t\t\t\t\tlocal price = ns.Climb.Price(climb, a, b, d)
\t\t\t\t\tchoice = choice + price
\t\t\t\t\tif price >= ns.Climb.WALL then
\t\t\t\t\t\tstep = step + WALLED
\t\t\t\t\tend
\t\t\t\tend
\t\t\tend
\t\tend
\t\tif override and override > 0 then
\t\t\tlocal fall = reverse and z[i] - z[ui] or z[ui] - z[i]
\t\t\tif fall > FALL and fall < NO_FALL then
\t\t\t\tchoice = choice + FALL_PRICE
\t\t\tend
\t\tend
\t\tif (u < N) ~= (v < N) then
\t\t\tlocal over, beside = u < N and v or u, u < N and u or v
\t\t\tlocal under = at[over + 1] + 1
\t\t\tif val[over + 1] == 1 and val[under] == 2 and z[over + 1] > z[under] + 3 and not at[-(beside + 1)] then
\t\t\t\tchoice = choice * CORNER
\t\t\tend
\t\tend
\t\tlocal gv = gu + choice
"""),
        # Each floor at a point's own spot is a place it may stand: the temple's was dropped for the ground 10 yd below.
        ("""\t\t\t\tif abs(z[n + 1] - z[m + 1]) <= ZTOL then
\t\t\t\t\tif not candidate.wet""", """\t\t\t\tif abs(z[n + 1] - z[m + 1]) <= ZTOL and (r > 0 or candidate.wet) then
\t\t\t\t\tif not candidate.wet"""),
        # The baked edges between entrances do not say which of them drop, so that is learned from the walks drawn: an
        # edge found to is remembered at its price and the walk searched again. Only where the ends are near enough for an
        # exact search: a walk across a zone would be searched a dozen times over for drops on open hillsides.
        ("""\t\tlocal g, distances, parent, stamp, closed = ag, areal, apar, astamp, aclosed
""", """\t\tlocal g, distances, parent, stamp, closed = ag, areal, apar, astamp, aclosed
"""),
        ("""\t\t\t\tlocal strong = strongRoads and Grid.roadEdges(st, u, true) or nil
""", """\t\t\t\tlocal strong = strongRoads and Grid.roadEdges(st, u, true) or nil
\t\t\t\tlocal falling = falls and falls[u]
"""),
        ("""relax(v, gu + choice * factor, ru + yardsOnRoad, u)""", """relax(v, gu + choice * factor + (falling and falling[v] or 0), ru + yardsOnRoad, u)"""),
        ("""relax(v, gu + yards * factor, ru + yards, u)
\t\t\t\t\t\tend
\t\t\t\t\tend
\t\t\t\tend
\t\t\tend
\t\tend
\t\tif not found then""", """relax(v, gu + yards * factor + (falling and falling[v] or 0), ru + yards, u)
\t\t\t\t\t\tend
\t\t\t\t\tend
\t\t\t\tend
\t\t\tend
\t\tend
\t\tif not found then"""),
        ("""\tlocal R = trees.R
\tfor i = #hops, 2, -1 do
""", """\tlocal R = trees.R
\tfor i = #hops, 2, -1 do
"""),
        ("""\t\t\t\tlocal nodes = trace(R, eb, {})
\t\t\t\taddAll(ka, nodes, #nodes, 1, -1)
\t\t\telse -- neighbouring entrances across a cluster border
""", """\t\t\t\tlocal nodes = trace(R, eb, {})
\t\t\t\taddAll(ka, nodes, #nodes, 1, -1)
\t\t\telse -- neighbouring entrances across a cluster border
"""),
        ("""\t-- Points carry the height of the surface they stand on; the returned cost uses""", """\tif ns.Climb and not (job and job.bare) then
\t\tif job then
\t\t\tjob.kept = job.kept or {}
\t\tend
\t\tlocal before = P.t[#P.t]
\t\tlocal clusters, nodes = ns.Climb.Around(st, P, function(k, node)
\t\t\treturn ((st.val[k] or grid(st, k))[node + 1] == 2 and swim or 1)
\t\t\t\t* (roadsOn and 1 + (offroad - 1) * (1 - Grid.roadNode(st, k, node)) or 1)
\t\t\t\t* (P.factor and P.factor(k, node) or 1)
\t\tend, roadsOn and function(k, node)
\t\t\treturn Grid.roadNode(st, k, node) > 0
\t\tend, job and job.kept or {})
\t\tif clusters then
\t\t\tseen = {}
\t\t\tfor _, list in pairs(P) do
\t\t\t\tif type(list) == "table" then
\t\t\t\t\tfor i = #list, 1, -1 do
\t\t\t\t\t\tlist[i] = nil
\t\t\t\t\tend
\t\t\t\tend
\t\t\tend
\t\t\tfor i = 1, #clusters do
\t\t\t\tadd(clusters[i], nodes[i])
\t\t\tend
\t\t\tcost = cost + max(0, P.t[#P.t] - before)
\t\tend
\t\tP.refuses = function(ax, ay, az, bx, by, bz)
\t\t\treturn ns.Climb.Refuses(st, { x = st.x0 + ax * st.cs, y = st.y0 + ay * st.cs, z = az },
\t\t\t\t{ x = st.x0 + bx * st.cs, y = st.y0 + by * st.cs, z = bz })
\t\tend
\tend

\t-- Points carry the height of the surface they stand on; the returned cost uses"""),
        ("""-- A goal no walk reaches from any place on its landmass""", """Prefer.run = run

-- A goal no walk reaches from any place on its landmass"""),
        # Planning prices walks with roads off: preferring roads changes which way a walk goes, never whether to walk,
        # and the bounds the planner prunes by stay as tight as with roads off.
        ("""-- Sliced A* and refinement share scratch trees; splitting adds hot-path calls and upvalues
local function run(map, from, to, waterCost, costOnly, hz, job)
\tif hz and hz.ConnectorWalk and hz.ConnectorWalk(from, to) then
\t\thz = nil
\tend
""", """-- The same hazards without the road preference, for what only asks what a walk costs.
local function Unroaded(hz)
\tif not (hz and hz.roads) then
\t\treturn hz
\tend
\thz.unroaded = hz.unroaded
\t\tor setmetatable({ roads = false, roadFactor = false, key = (hz.key:gsub(":roads:[^:]*", "")) }, { __index = hz })
\treturn hz.unroaded
end
Path.Unroaded = Unroaded
-- The road preference without the hazards, for a short walk to a flight master or dock, which no hazard may turn away.
local function Unhazarded(hz)
\tif not hz.roads then
\t\treturn nil
\tend
\thz.unhazarded = hz.unhazarded
\t\tor {
\t\t\troads = hz.roads,
\t\t\troadFactor = hz.roadFactor,
\t\t\tkey = "connector:roads:" .. tostring(hz.roadFactor),
\t\t\tPoint = function()
\t\t\t\treturn 1
\t\t\tend,
\t\t\tCharged = function()
\t\t\t\treturn false
\t\t\tend,
\t\t\tNear = function()
\t\t\t\treturn false
\t\t\tend,
\t\t}
\treturn hz.unhazarded
end
-- How far in yards a straight line may pass from a road point of the walk it replaces. A town's streets are narrow, and
-- 8 yd from one is grass or a wall.
local ROAD_TOLERANCE, TOWN_TOLERANCE = 8, 6
-- The town both places are in (ns.Towns, baked beside the road edges). Its stretch, if any, takes the place of
-- TOWN_STRETCH there.
local function TownOf(map, from, to)
\tlocal function within(t, p)
\t\treturn t[2] == map and p.x >= t[3] and p.x <= t[5] and p.y >= t[4] and p.y <= t[6]
\tend
\tfor _, t in ipairs(ns.Towns or {}) do
\t\tif within(t, from) and within(t, to) then
\t\t\treturn t
\t\tend
\tend
end

-- What run asks while roads are preferred, in one table: a function may have no more than 60 upvalues.
local Prefer = { unwalled = unwalled }

function Prefer.near(map, from, to)
\treturn Grid.roadTolerance or TownOf(map, from, to) and TOWN_TOLERANCE or ROAD_TOLERANCE
end

-- Whether the straight line from a to b passes closely every road point among path entries first..last.
function Prefer.along(P, ax, ay, bx, by, first, last)
\tlocal dx, dy = bx - ax, by - ay
\tlocal long, most = dx * dx + dy * dy, P.near
\tfor i = first, last do
\t\tif P.r[i] == (P.r[i - 1] or 0) then
\t\t\tlocal x, y = P.sx[i] - ax, P.sy[i] - ay
\t\t\tlocal t = long > 0 and max(0, min(1, (x * dx + y * dy) / long)) or 0
\t\t\tif (x - t * dx) ^ 2 + (y - t * dy) ^ 2 > most * most + 1e-9 then
\t\t\t\treturn false
\t\t\tend
\t\tend
\tend
\treturn true
end

-- A drawn corner sharper than this is rounded into an arc of joints no sharper than the second, leaving each leg at
-- most this many yards before the corner and passing at most this far inside it. A turn back on itself is kept.
local ROUND_JOINT, ROUND_STEP, ROUND_REACH, ROUND_DEPTH, ROUND_MOST = math.rad(25), math.rad(22), 8, 2, math.rad(160)

-- The node a drawn point at height z stands on.
local function under(st, x, y, z)
\tlocal k, cell = locate(st, x, y)
\tif not k then
\t\treturn nil
\tend
\tlocal node, gap = standing(st, k, cell, z, x, y)
\tif node and gap <= ZTOL then
\t\treturn k, node
\tend
end

-- Whether the line through these points can be walked floor to floor, keeping out of water the corner was not in and
-- of ground a hazard profile charges more than the corner did. Gives each point the height it is walked at.
local function walkRound(st, P, line, corner)
\tlocal k, node = under(st, line[1].x, line[1].y, line[1].z)
\tlocal last = line[#line]
\tlocal wk, wn = under(st, last.x, last.y, last.z)
\tlocal ck, cn = under(st, corner.x, corner.y, corner.z or corner.ground)
\tif not (k and wk and ck) then
\t\treturn false
\tend
\tlocal water, limit = false, P.factor and 1
\tfor _, on in ipairs({ { k, node }, { ck, cn }, { wk, wn } }) do
\t\twater = water or grid(st, on[1])[on[2] + 1] == 2
\t\tlimit = limit and max(limit, P.factor(on[1], on[2]))
\tend
\tfor i = 2, #line do
\t\tlocal a, b = line[i - 1], line[i]
\t\tk, node = toward(st, P, k, node, (a.x - st.x0) / st.cs, (a.y - st.y0) / st.cs, (b.x - st.x0) / st.cs,
\t\t\t(b.y - st.y0) / st.cs, water, limit, nil, false, i == #line and wk or nil, i == #line and wn or nil)
\t\tif not k then
\t\t\treturn false
\t\tend
\t\tgrid(st, k)
\t\t-- the line's own height where the floor is near it: a node's is one for its whole cell, and dips a sloping line
\t\tif math.abs(st.z[k][node + 1] - b.z) > ZTOL then
\t\t\tb.z = st.z[k][node + 1]
\t\tend
\tend
\treturn k == wk and node == wn
end

-- The points that replace corner b between a and c, or nil when no arc there can be walked.
local function arc(st, P, a, b, c, bend)
\tlocal ux, uy, vx, vy = b.x - a.x, b.y - a.y, c.x - b.x, c.y - b.y
\tlocal l1, l2 = sqrt(ux * ux + uy * uy), sqrt(vx * vx + vy * vy)
\tlocal az, bz, cz = a.z or a.ground, b.z or b.ground, c.z or c.ground
\tif not (az and bz and cz) or math.abs(bend) > ROUND_MOST then
\t\treturn nil
\tend
\tux, uy, vx, vy = ux / l1, uy / l1, vx / l2, vy / l2
\tlocal turned = math.abs(bend)
\tlocal reach = min(l1 / 2, l2 / 2, ROUND_REACH, ROUND_DEPTH / math.tan(turned / 4))
\t-- an arc shorter than this is no rounder than the corner
\tif reach < 1.5 then
\t\treturn nil
\tend
\tfor _ = 1, 2 do
\t\tlocal function before(d)
\t\t\treturn { map = b.map, x = b.x - ux * d, y = b.y - uy * d, z = bz + (az - bz) * d / l1 }
\t\tend
\t\tlocal function after(d)
\t\t\treturn { map = b.map, x = b.x + vx * d, y = b.y + vy * d, z = bz + (cz - bz) * d / l2 }
\t\tend
\t\tlocal first, last = before(reach), after(reach)
\t\tlocal line = { before(min(l1, reach + 4)), first }
\t\tlocal n = math.ceil(turned / ROUND_STEP)
\t\tlocal chord = 2 * reach / math.tan(turned / 2) * math.sin(turned / (2 * n))
\t\tlocal x, y, heading = first.x, first.y, math.atan2(uy, ux)
\t\tfor i = 1, n - 1 do
\t\t\tlocal to = heading + (i - 0.5) * bend / n
\t\t\tx, y = x + chord * math.cos(to), y + chord * math.sin(to)
\t\t\tline[#line + 1] = { map = b.map, x = x, y = y, z = bz }
\t\tend
\t\tline[#line + 1] = last
\t\tline[#line + 1] = after(min(l2, reach + 4))
\t\tif walkRound(st, P, line, b) then
\t\t\ttable.remove(line)
\t\t\ttable.remove(line, 1)
\t\t\treturn line
\t\tend
\t\treach = reach / 2
\tend
end

-- Rounds the drawn line's corners. A corner where that cannot be checked stays, marked sharp; one at a jump or under
-- cover is left alone. With checked, no arc goes over ground that is worse to walk than the corner.
local function rounded(st, P, points, checked)
\tlocal out = { points[1] }
\tlocal function add(point)
\t\tlocal last = out[#out]
\t\tif (point.x - last.x) ^ 2 + (point.y - last.y) ^ 2 > 0.01 then
\t\t\tout[#out + 1] = point
\t\tend
\tend
\tfor i = 2, #points - 1 do
\t\tlocal a, b, c = points[i - 1], points[i], points[i + 1]
\t\tlocal ux, uy, vx, vy = b.x - a.x, b.y - a.y, c.x - b.x, c.y - b.y
\t\tlocal bend = math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
\t\tlocal line
\t\tif math.abs(bend) > ROUND_JOINT then
\t\t\tif not (a.jump or b.jump or a.depth or b.depth or c.depth or a.depthCut or b.depthCut) then
\t\t\t\tline = arc(st, P, a, b, c, bend)
\t\t\t\tif line and checked then
\t\t\t\t\tlocal round = { out[#out] }
\t\t\t\t\tfor j, point in ipairs(line) do
\t\t\t\t\t\tround[j + 1] = point
\t\t\t\t\tend
\t\t\t\t\tround[#round + 1] = c
\t\t\t\t\tif not ns.Climb.AsGood(st, { out[#out], b, c }, round) then
\t\t\t\t\t\tline = nil
\t\t\t\t\tend
\t\t\t\tend
\t\t\tend
\t\t\tb.sharp = not line or nil
\t\tend
\t\tif line then
\t\t\tfor j, point in ipairs(line) do
\t\t\t\t-- marks the segments that are new geometry: the ones ending on the arc past its first point
\t\t\t\tpoint.arc = j > 1 or nil
\t\t\t\tadd(point)
\t\t\tend
\t\telse
\t\t\tout[#out + 1] = b
\t\tend
\tend
\tif #points > 1 then
\t\tout[#out + 1] = points[#points]
\tend
\treturn out
end

-- On a pier, a bridge or another walkway with water or a drop on both sides, the drawn line moves to the middle of
-- what can be walked. The walking data knows that no finer than its cells, so the middle is read across them every few
-- yards and averaged along the walk. Wider than WIDE yards between its edges, or bounded by what rises from it, ground
-- is open and the line is left where it is.
local SPACING, WIDE, LOOK, BLEND, SHIFT, SLACK, PASSES, DRIFT, CLEAR = 4, 34, 12, 15, 12, 3, 3, 0.5, 8

-- The height of the walking surface at (x, y) within 3 yards of z, dry ground only unless the walk swims there.
local function floorAt(st, x, y, z, wet)
\tlocal k, cell = locate(st, x, y)
\tlocal val = k and grid(st, k)
\tif not val then
\t\treturn nil
\tend
\tlocal best
\tlocal node, heights, at = cell, st.z[k], st.at[k]
\twhile node do
\t\tlocal v = val[node + 1]
\t\tif v == 1 or wet and v == 2 then
\t\t\tlocal h = heights[node + 1]
\t\t\tif math.abs(h - z) <= 3 and (not best or math.abs(h - z) < math.abs(best - z)) then
\t\t\t\tbest = h
\t\t\tend
\t\tend
\t\tnode = node == cell and at[-(cell + 1)] or node + 1
\t\tif node and at[node + 1] ~= cell then
\t\t\tnode = nil
\t\tend
\tend
\treturn best
end

-- Whether cell ground past an edge at height z is water or lies well below.
local function fallsAway(st, x, y, z)
\tlocal k, cell = locate(st, x, y)
\tlocal val = k and grid(st, k)
\tif not val then
\t\treturn false
\tend
\tlocal node, heights, at = cell, st.z[k], st.at[k]
\twhile node do
\t\tif val[node + 1] == 2 or val[node + 1] == 1 and heights[node + 1] < z - 3 then
\t\t\treturn true
\t\tend
\t\tnode = node == cell and at[-(cell + 1)] or node + 1
\t\tif node and at[node + 1] ~= cell then
\t\t\tnode = nil
\t\tend
\tend
\treturn false
end

-- How far from (x, y) along (nx, ny) the walkable cells reach, when they end within WIDE at water or a drop.
local function reach(st, x, y, z, wet, nx, ny)
\tlocal fx, fy = (x - st.x0) / st.cs, (y - st.y0) / st.cs
\tlocal sx, sy = nx > 0 and 1 or -1, ny > 0 and 1 or -1
\tlocal alongX, alongY = nx ~= 0 and st.cs / math.abs(nx) or huge, ny ~= 0 and st.cs / math.abs(ny) or huge
\tlocal atX = nx ~= 0 and (sx > 0 and floor(fx) + 1 - fx or fx - floor(fx)) * alongX or huge
\tlocal atY = ny ~= 0 and (sy > 0 and floor(fy) + 1 - fy or fy - floor(fy)) * alongY or huge
\twhile true do
\t\tlocal d = min(atX, atY)
\t\tif d > WIDE then
\t\t\treturn nil
\t\tend
\t\tif atX <= atY then
\t\t\tatX = atX + alongX
\t\telse
\t\t\tatY = atY + alongY
\t\tend
\t\tlocal px, py = x + nx * (d + 0.01), y + ny * (d + 0.01)
\t\tlocal h = floorAt(st, px, py, z, wet)
\t\tif not h then
\t\t\treturn fallsAway(st, px, py, z) and d or nil
\t\tend
\t\tz = h
\tend
end

-- How far left of where it is a sample heading along (dx, dy) would be in the middle of a walkway.
local function sideways(st, sample, dx, dy)
\tlocal x, y = sample.x, sample.y
\tlocal h = floorAt(st, x, y, sample.z, sample.wet)
\tlocal left = h and reach(st, x, y, h, sample.wet, -dy, dx)
\tlocal right = left and reach(st, x, y, h, sample.wet, dy, -dx)
\tif not right or left + right > WIDE then
\t\treturn 0
\tend
\treturn max(-SHIFT, min(SHIFT, (left - right) / 2))
end

-- Whether the straight line from a to b crosses only cells the walk itself could step between, floor to floor, landing
-- on dry ground unless an end of it is in water. A pull asks more of a dry line: clearance that no step between two
-- cells over water has, so no pull would ever run down the middle of a pier.
local stepK, stepN, nextK, nextN, stepCost = {}, {}, {}, {}, {}
local function straight(st, P, a, b)
\tlocal k, node = under(st, a.x, a.y, a.z)
\tlocal wk, wn = under(st, b.x, b.y, b.z)
\tif not (k and wk) then
\t\treturn false
\tend
\tlocal water = grid(st, k)[node + 1] == 2 or grid(st, wk)[wn + 1] == 2
\tlocal limit = P.factor and max(1, P.factor(k, node), P.factor(wk, wn))
\tlocal fx, fy = (a.x - st.x0) / st.cs, (a.y - st.y0) / st.cs
\tlocal tx, ty = (b.x - st.x0) / st.cs, (b.y - st.y0) / st.cs
\tlocal x, y, ex, ey = floor(fx), floor(fy), floor(tx), floor(ty)
\tlocal dx, dy = tx - fx, ty - fy
\tlocal sx, sy = dx > 0 and 1 or -1, dy > 0 and 1 or -1
\tlocal alongX, alongY = dx ~= 0 and 1 / math.abs(dx) or huge, dy ~= 0 and 1 / math.abs(dy) or huge
\tlocal atX = (sx > 0 and x + 1 - fx or fx - x) * alongX
\tlocal atY = (sy > 0 and y + 1 - fy or fy - y) * alongY
\tlocal ks, ns_, count = { k }, { node }, 1
\twhile x ~= ex or y ~= ey do
\t\ttick()
\t\tlocal mx, my = 0, 0
\t\tif x == ex then
\t\t\tmy = sy
\t\telseif y == ey then
\t\t\tmx = sx
\t\telseif math.abs(atX - atY) < 1e-9 then
\t\t\tmx, my = sx, sy
\t\telseif atX < atY then
\t\t\tmx = sx
\t\telse
\t\t\tmy = sy
\t\tend
\t\tif mx ~= 0 then
\t\t\tatX = atX + alongX
\t\tend
\t\tif my ~= 0 then
\t\t\tatY = atY + alongY
\t\tend
\t\t-- a diagonal passes the corner of the cells to either side, which must be dry ground too
\t\tif mx ~= 0 and my ~= 0 and not water then
\t\t\tlocal z = st.z[ks[1]][ns_[1] + 1]
\t\t\tlocal beside = floorAt(st, st.x0 + (x + mx + 0.5) * st.cs, st.y0 + (y + 0.5) * st.cs, z)
\t\t\tif not (beside and floorAt(st, st.x0 + (x + 0.5) * st.cs, st.y0 + (y + my + 0.5) * st.cs, z)) then
\t\t\t\treturn false
\t\t\tend
\t\tend
\t\tlocal kk, nn, kept = {}, {}, 0
\t\tfor i = 1, count do
\t\t\tfor j = 1, Grid.neighbours(st, ks[i], ns_[i], x, y, mx, my, true, stepK, stepN, stepCost) do
\t\t\t\tlocal tk, tn = stepK[j], stepN[j]
\t\t\t\tlocal dry = water or grid(st, tk)[tn + 1] ~= 2
\t\t\t\tif dry and stepCost[j] == 0 and (not limit or P.factor(tk, tn) <= limit) then
\t\t\t\t\tlocal seen = false
\t\t\t\t\tfor m = 1, kept do
\t\t\t\t\t\tseen = seen or kk[m] == tk and nn[m] == tn
\t\t\t\t\tend
\t\t\t\t\tif not seen then
\t\t\t\t\t\tkept = kept + 1
\t\t\t\t\t\tkk[kept], nn[kept] = tk, tn
\t\t\t\t\tend
\t\t\t\tend
\t\t\tend
\t\tend
\t\tif kept == 0 then
\t\t\treturn false
\t\tend
\t\tks, ns_, count = kk, nn, kept
\t\tx, y = x + mx, y + my
\tend
\tfor i = 1, count do
\t\tif ks[i] == wk and ns_[i] == wn then
\t\t\treturn true
\t\tend
\tend
\treturn false
end

-- One stretch of the line with no jump or cover in it, moved to the middle and simplified again.
local function centre(st, P, run, mask)
\tlocal samples, along = {}, 0
\tfor i = 1, #run do
\t\tlocal a, b = run[i], run[i + 1]
\t\tlocal za = a.z or a.ground
\t\tsamples[#samples + 1] = { point = a, x = a.x, y = a.y, z = za, at = along, seg = i }
\t\tif b then
\t\t\tlocal dx, dy, zb = b.x - a.x, b.y - a.y, b.z or b.ground
\t\t\tlocal length = sqrt(dx * dx + dy * dy)
\t\t\tlocal n = math.ceil(length / SPACING)
\t\t\tfor j = 1, n - 1 do
\t\t\t\tlocal t = j / n
\t\t\t\tsamples[#samples + 1] =
\t\t\t\t\t{ x = a.x + dx * t, y = a.y + dy * t, z = za + (zb - za) * t, at = along + length * t, seg = i }
\t\t\tend
\t\t\talong = along + length
\t\tend
\tend
\tlocal n = #samples
\tfor i = 1, n do
\t\tlocal at = samples[i]
\t\tlocal k, node = under(st, at.x, at.y, at.z)
\t\tat.wet = k ~= nil and grid(st, k)[node + 1] == 2
\t\t-- the ground's own height, so simplifying pass after pass cannot drift off it
\t\tat.z = floorAt(st, at.x, at.y, at.z, at.wet) or at.z
\t\tat.hx, at.hy = at.x, at.y
\t\tslice()
\tend
\t-- the point of the line so many yards from its start
\tlocal function spotAt(where, from)
\t\tlocal i = from
\t\twhile i > 1 and samples[i].at > where do
\t\t\ti = i - 1
\t\tend
\t\twhile i < n - 1 and samples[i + 1].at < where do
\t\t\ti = i + 1
\t\tend
\t\tlocal a, b = samples[i], samples[i + 1]
\t\tlocal t = b.at > a.at and max(0, min(1, (where - a.at) / (b.at - a.at))) or 0
\t\treturn a.hx + (b.hx - a.hx) * t, a.hy + (b.hy - a.hy) * t
\tend
\tfor i = 2, n - 1 do
\t\tlocal sample = samples[i]
\t\tlocal ax, ay = spotAt(sample.at - LOOK, i)
\t\tlocal bx, by = spotAt(sample.at + LOOK, i)
\t\tlocal dx, dy = bx - ax, by - ay
\t\tlocal length = sqrt(dx * dx + dy * dy)
\t\tif length > 0.1 then
\t\t\tsample.dx, sample.dy = dx / length, dy / length
\t\t\tsample.off = sideways(st, sample, sample.dx, sample.dy)
\t\tend
\t\tslice() -- one sample looks across many cells
\tend
\t-- averaged along the walk, so a staircase of cells does not swing the line; the ends stay where they are
\tfor i = 1, n do
\t\tlocal sample = samples[i]
\t\tlocal sum, weight = 0, 0
\t\tfor _, step in ipairs({ -1, 1 }) do
\t\t\tlocal j = step == 1 and i or i - 1
\t\t\twhile j >= 1 and j <= n and math.abs(samples[j].at - sample.at) <= BLEND do
\t\t\t\tlocal w = BLEND + SPACING - math.abs(samples[j].at - sample.at)
\t\t\t\tsum, weight, j = sum + (samples[j].off or 0) * w, weight + w, j + step
\t\t\tend
\t\tend
\t\tlocal ramp = min(sample.at, samples[n].at - sample.at)
\t\tsample.shift = sample.dx and max(-ramp, min(ramp, sum / weight)) or 0
\t\tsample.hz = sample.z
\t\tslice()
\tend
\t-- nor at all near where centring was found to do harm
\tfor i = 1, n do
\t\tlocal sample = samples[i]
\t\tfor _, spot in ipairs(mask) do
\t\t\tif (sample.x - spot.x) ^ 2 + (sample.y - spot.y) ^ 2 < CLEAR ^ 2 then
\t\t\t\tsample.shift = 0
\t\t\tend
\t\tend
\tend
\t-- sideways only gradually, seen from either end
\tlocal function ease(first, last_, step)
\t\tfor i = first, last_, step do
\t\t\tlocal sample, before = samples[i], samples[i - step]
\t\t\tlocal most = DRIFT * math.abs(sample.at - before.at)
\t\t\tsample.shift = sample.dx and max(before.shift - most, min(before.shift + most, sample.shift)) or 0
\t\tend
\tend
\tease(2, n, 1)
\tease(n - 1, 1, -1)
\tlocal function place(sample)
\t\tsample.x, sample.y, sample.z, sample.moved = sample.hx, sample.hy, sample.hz, nil
\t\tif math.abs(sample.shift) > 0.5 then
\t\t\tlocal x, y = sample.hx - sample.dy * sample.shift, sample.hy + sample.dx * sample.shift
\t\t\tlocal h = floorAt(st, x, y, sample.hz, sample.wet)
\t\t\tif h then
\t\t\t\tsample.x, sample.y, sample.z, sample.moved = x, y, h, true
\t\t\tend
\t\tend
\tend
\tfor i = 1, n do
\t\tplace(samples[i])
\t\tslice()
\tend
\t-- Where a moved segment cannot be walked, the whole stretch round it gives up half its shift, and in the end all of
\t-- it: putting single samples back would leave the line stepping sideways and back.
\tlocal last = 3
\tfor round = 1, last do
\t\tlocal failed = {}
\t\tfor i = 2, n do
\t\t\tlocal a, b = samples[i - 1], samples[i]
\t\t\tif (a.moved or b.moved) and not straight(st, P, a, b) then
\t\t\t\tfailed[#failed + 1] = i
\t\t\tend
\t\t\tslice()
\t\tend
\t\tif #failed == 0 then
\t\t\tbreak
\t\tend
\t\tlocal scale = {}
\t\tfor _, i in ipairs(failed) do
\t\t\tfor _, step in ipairs({ -1, 1 }) do
\t\t\t\tlocal j = step == 1 and i or i - 1
\t\t\t\twhile j >= 1 and j <= n and math.abs(samples[j].at - samples[i].at) <= BLEND do
\t\t\t\t\t-- least at the failure, easing back to the whole shift at BLEND yards from it
\t\t\t\t\tlocal near = math.abs(samples[j].at - samples[i].at) / BLEND
\t\t\t\t\tlocal keep = round == last and near or (1 + near) / 2
\t\t\t\t\tscale[j], j = min(scale[j] or 1, keep), j + step
\t\t\t\tend
\t\t\tend
\t\tend
\t\tfor j, keep in pairs(scale) do
\t\t\tsamples[j].shift = samples[j].shift * keep
\t\t\tplace(samples[j])
\t\tend
\tend
\tlocal moved = false
\tfor i = 1, n do
\t\tmoved = moved or samples[i].moved
\tend
\tif not moved then
\t\treturn run
\tend
\t-- Simplify: the furthest sample a straight line reaches while passing every one between within SLACK yards and
\t-- at its height. Samples nothing moved are held to the line as pulled.
\tlocal function near(i, j)
\t\tlocal a, b = samples[i], samples[j]
\t\tlocal dx, dy = b.x - a.x, b.y - a.y
\t\tlocal long = dx * dx + dy * dy
\t\tlocal shifted = a.moved or b.moved
\t\tfor k = i + 1, j - 1 do
\t\t\tlocal c = samples[k]
\t\t\tshifted = shifted or c.moved
\t\t\tlocal t = long > 0 and max(0, min(1, ((c.x - a.x) * dx + (c.y - a.y) * dy) / long)) or 0
\t\t\tlocal most = c.moved and SLACK or 0.3
\t\t\tif
\t\t\t\t(c.x - a.x - t * dx) ^ 2 + (c.y - a.y - t * dy) ^ 2 > most * most
\t\t\t\tor math.abs(a.z + (b.z - a.z) * t - c.z) > GRADE
\t\t\tthen
\t\t\t\treturn false
\t\t\tend
\t\tend
\t\treturn true, shifted
\tend
\tlocal out, i = { run[1] }, 1
\twhile i < n do
\t\tlocal j = i + 1
\t\twhile j < n do
\t\t\tlocal fits, shifted = near(i, j + 1)
\t\t\tif not fits or shifted and not straight(st, P, samples[i], samples[j + 1]) then
\t\t\t\tbreak
\t\t\tend
\t\t\tj = j + 1
\t\t\tslice()
\t\tend
\t\tlocal sample = samples[j]
\t\tif j == n or not sample.moved and sample.point then
\t\t\tout[#out + 1] = sample.point
\t\telse
\t\t\tout[#out + 1] = { map = run[1].map, x = sample.x, y = sample.y, z = sample.z }
\t\tend
\t\ti = j
\t\ttick()
\tend
\treturn out
end

-- Drops the little steps left in the line: a point on a leg shorter than STUB yards, when the straight line past it
-- stays within 2 yards of every point dropped, keeps their height and can be walked.
local STUB = 5
local function tidy(st, P, points)
\tlocal out, dropped = { points[1] }, {}
\tfor i = 2, #points - 1 do
\t\tlocal a, b, c = out[#out], points[i], points[i + 1]
\t\tlocal dx, dy = c.x - a.x, c.y - a.y
\t\tlocal long = dx * dx + dy * dy
\t\tlocal az, cz = a.z or a.ground, c.z or c.ground
\t\tlocal short = (b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 < STUB ^ 2 or (c.x - b.x) ^ 2 + (c.y - b.y) ^ 2 < STUB ^ 2
\t\tlocal drop = short and az and cz and long > 0 and not (a.jump or b.jump or a.depth or b.depth or c.depth)
\t\tif drop then
\t\t\tdropped[#dropped + 1] = b
\t\t\tfor _, d in ipairs(dropped) do
\t\t\t\tlocal t = max(0, min(1, ((d.x - a.x) * dx + (d.y - a.y) * dy) / long))
\t\t\t\tlocal dz = d.z or d.ground
\t\t\t\tdrop = drop and (d.x - a.x - t * dx) ^ 2 + (d.y - a.y - t * dy) ^ 2 <= 4
\t\t\t\t\tand math.abs(az + (cz - az) * t - dz) <= GRADE
\t\t\tend
\t\t\tdrop = drop and straight(st, P, { x = a.x, y = a.y, z = az }, { x = c.x, y = c.y, z = cz })
\t\tend
\t\tif not drop then
\t\t\t-- a point kept for its height still need not step sideways
\t\t\tif short and long > 0 and not (a.jump or b.jump or a.depth or b.depth or c.depth) then
\t\t\t\tlocal t = max(0, min(1, ((b.x - a.x) * dx + (b.y - a.y) * dy) / long))
\t\t\t\tlocal x, y = a.x + dx * t, a.y + dy * t
\t\t\t\tlocal on = { x = x, y = y, z = b.z or b.ground }
\t\t\t\tif
\t\t\t\t\t(b.x - x) ^ 2 + (b.y - y) ^ 2 <= 9
\t\t\t\t\tand t > 0
\t\t\t\t\tand t < 1
\t\t\t\t\tand on.z
\t\t\t\t\tand az
\t\t\t\t\tand cz
\t\t\t\t\tand straight(st, P, { x = a.x, y = a.y, z = az }, on)
\t\t\t\t\tand straight(st, P, on, { x = c.x, y = c.y, z = cz })
\t\t\t\tthen
\t\t\t\t\tb.x, b.y = x, y
\t\t\t\tend
\t\t\tend
\t\t\tout[#out + 1], dropped = b, {}
\t\tend
\tend
\tif #points > 1 then
\t\tout[#out + 1] = points[#points]
\tend
\treturn out
end

local function centred(st, P, points, mask)
\tlocal out, run, moved = {}, {}, false
\tlocal function flush()
\t\tif #run > 2 or #run == 2 then
\t\t\t-- each pass reads the middle again from where the last one left the line
\t\t\tfor _ = 1, PASSES do
\t\t\t\tlocal before = run
\t\t\t\trun = centre(st, P, run, mask)
\t\t\t\tif run == before then
\t\t\t\t\tbreak
\t\t\t\tend
\t\t\t\tmoved = true
\t\t\tend
\t\t\tfor _, point in ipairs(run) do
\t\t\t\tout[#out + 1] = point
\t\t\tend
\t\telseif run[1] then
\t\t\tout[#out + 1] = run[1]
\t\tend
\t\trun = {}
\tend
\tfor _, point in ipairs(points) do
\t\tif point.depth or point.depthCut or not (point.z or point.ground) then
\t\t\tflush()
\t\t\tout[#out + 1] = point
\t\telse
\t\t\trun[#run + 1] = point
\t\t\tif point.jump then
\t\t\t\tflush()
\t\t\tend
\t\tend
\tend
\tflush()
\treturn moved and tidy(st, P, out) or nil
end

-- Yards of a drawn line along the very edge of a walkway. A cell counts as floor if any part of it is, so a walkway's
-- outer yards may be in the air beside it.
local EDGE = 6
-- How sharp a joint may be that takes a line off an edge.
local TURNED = math.rad(60)
local function brink(st, points)
\tlocal yards = 0
\tfor i = 2, #points do
\t\tlocal a, b = points[i - 1], points[i]
\t\tlocal az, bz = a.z or a.ground, b.z or b.ground
\t\tlocal dx, dy = b.x - a.x, b.y - a.y
\t\tlocal length = sqrt(dx * dx + dy * dy)
\t\tif az and bz and length > 0.1 and not (a.jump or a.depth) then
\t\t\tdx, dy = dx / length, dy / length
\t\t\tlocal n = math.ceil(length / SPACING)
\t\t\tfor j = 1, n do
\t\t\t\tlocal d = (j - 0.5) / n
\t\t\t\tlocal x, y = a.x + dx * length * d, a.y + dy * length * d
\t\t\t\tlocal h = floorAt(st, x, y, az + (bz - az) * d)
\t\t\t\tlocal left = h and reach(st, x, y, h, false, -dy, dx)
\t\t\t\tlocal right = left and reach(st, x, y, h, false, dy, -dx)
\t\t\t\tif right and left + right <= WIDE and min(left, right) < min(EDGE, (left + right) / 2 - 1) then
\t\t\t\t\tyards = yards + length / n
\t\t\t\tend
\t\t\t\tslice()
\t\t\tend
\t\tend
\tend
\treturn yards
end

-- Centring is kept only where it leaves the line no more crooked, no wetter and no further off the floor than it was:
-- a smooth line matters more than the exact middle. But a line along the very edge may turn more to get off it.
local ZIG, ON, SAME = math.rad(20), 0.35, math.rad(1.5)

-- How crooked a drawn line is: what it turns, turns back and forth, joints over a rounded one's, and the sharpest.
local function crooked(points, over, spots)
\tlocal turn, zigzags, joints, worst, last, before = 0, 0, 0, 0, 0, nil
\tfor i = 2, #points do
\t\tlocal dx, dy = points[i].x - points[i - 1].x, points[i].y - points[i - 1].y
\t\tif dx * dx + dy * dy > 0.01 then
\t\t\tlocal heading = math.atan2(dy, dx)
\t\t\tif before then
\t\t\t\tlocal bend = (heading - before + math.pi) % (2 * math.pi) - math.pi
\t\t\t\tlocal size = math.abs(bend)
\t\t\t\tturn = turn + size
\t\t\t\tif size > ROUND_JOINT + 0.0002 then
\t\t\t\t\tjoints, worst = joints + 1, max(worst, size)
\t\t\t\tend
\t\t\t\tlocal back = bend * last < 0 and size > ZIG and math.abs(last) > ZIG
\t\t\t\tif back then
\t\t\t\t\tzigzags = zigzags + 1
\t\t\t\tend
\t\t\t\tif spots and (back or size > over) then
\t\t\t\t\tspots[#spots + 1] = points[i - 1]
\t\t\t\tend
\t\t\t\tlast = bend
\t\t\tend
\t\t\tbefore = heading
\t\tend
\tend
\treturn turn, zigzags, joints, worst
end

-- Yards of a drawn line over water, and at heights with no floor.
local function astray(st, points, spots)
\tlocal wet, off = 0, 0
\tfor i = 2, #points do
\t\tlocal a, b = points[i - 1], points[i]
\t\tlocal az, bz = a.z or a.ground, b.z or b.ground
\t\tif az and bz and not (a.jump or a.depth) then
\t\t\tlocal length = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
\t\t\tlocal n = max(1, math.ceil(length / 2))
\t\t\tfor j = 1, n do
\t\t\t\tlocal t = (j - 0.5) / n
\t\t\t\tlocal x, y, z = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, az + (bz - az) * t
\t\t\t\tif not floorAt(st, x, y, z) and not (ns.Climb and ns.Climb.Decked(st, x, y, z)) then
\t\t\t\t\tif floorAt(st, x, y, z, true) then
\t\t\t\t\t\twet = wet + length / n
\t\t\t\t\telse
\t\t\t\t\t\toff = off + length / n
\t\t\t\t\tend
\t\t\t\t\tif spots then
\t\t\t\t\t\tspots[#spots + 1] = { x = x, y = y }
\t\t\t\t\tend
\t\t\t\tend
\t\t\t\tslice() -- each point asks for a floor or two
\t\t\tend
\t\tend
\tend
\treturn wet, off
end

-- Whether the stretch new is as smooth and as well placed as old, and how much more it turns to get off an edge. Where
-- it is not, the places at fault go into spots.
local function noWorse(st, old, new, spots)
\tlocal turn, zigzags, joints, worst = crooked(old)
\tlocal t, z, j, w = crooked(new)
\tlocal smooth = z <= zigzags and j <= joints and w <= worst + SAME
\tlocal wet, off = astray(st, old)
\tlocal found = {}
\tlocal newWet, newOff = astray(st, new, found)
\tlocal placed = newWet <= wet and newOff <= off
\tif smooth and placed and t <= turn + 0.001 then
\t\treturn true, 0
\tend
\t-- a joint more is fair for a turn back and forth less, and one sharp bend for a line that is far straighter
\tif z <= zigzags and z + j <= zigzags + joints
\t\tand (w <= max(worst + SAME, TURNED) or z < zigzags and t < turn * 0.6) then
\t\t-- off the edge at last; a step in the maps' heights on the way may read as a few yards with no floor
\t\tlocal gain = brink(st, old) - brink(st, new)
\t\tlocal most = 4
\t\tif ns.Climb then
\t\t\tgain, most = max(gain, ns.Climb.Aside(st, old) - ns.Climb.Aside(st, new)), 3
\t\tend
\t\tif gain >= 2 * SPACING and (not ns.Climb or math.deg(t - turn) <= gain)
\t\t\tand newWet + newOff <= wet + off + min(most, gain / 10) then
\t\t\treturn true, max(0, t - turn)
\t\tend
\tend
\tif not smooth or t > turn + 0.001 then
\t\tcrooked(new, max(worst + SAME, ROUND_JOINT + 0.0002), spots)
\tend
\tif not placed then
\t\tfor _, spot in ipairs(found) do
\t\t\tspots[#spots + 1] = spot
\t\tend
\tend
\treturn false, 0
end

-- How far along the line (x, y, z) lies on it, searching from segment i and no further than so many yards from the
-- start, and the segment found.
local function onLine(line, along, i, from, to, x, y, z)
\twhile i < #line and along[i] <= to do
\t\tlocal a, b = line[i], line[i + 1]
\t\tlocal dx, dy = b.x - a.x, b.y - a.y
\t\tlocal long = dx * dx + dy * dy
\t\tlocal t = long > 0 and max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / long)) or 0
\t\tif (x - a.x - t * dx) ^ 2 + (y - a.y - t * dy) ^ 2 <= ON * ON then
\t\t\tlocal az, bz = a.z or a.ground, b.z or b.ground
\t\t\tlocal s = along[i] + t * (along[i + 1] - along[i])
\t\t\tif s >= from - 0.5 and (not (z and az and bz) or math.abs(az + (bz - az) * t - z) <= 3) then
\t\t\t\treturn s, i
\t\t\tend
\t\tend
\t\ti = i + 1
\tend
end

-- The centred line, with each stretch where it leaves the uncentred one judged against the stretch it replaces.
local function choose(st, old, new, again)
\tlocal along = { 0 }
\tfor i = 2, #old do
\t\talong[i] = along[i - 1] + sqrt((old[i].x - old[i - 1].x) ^ 2 + (old[i].y - old[i - 1].y) ^ 2)
\tend
\tlocal at, shared = {}, {}
\tlocal seg, pos, gone = 1, 0, 0
\tfor k = 1, #new do
\t\tlocal point, before = new[k], new[k - 1]
\t\tlocal z = point.z or point.ground
\t\tif before then
\t\t\tgone = gone + sqrt((point.x - before.x) ^ 2 + (point.y - before.y) ^ 2)
\t\tend
\t\tlocal found, i = onLine(old, along, seg, pos, pos + gone + 60, point.x, point.y, z)
\t\tif found and before and at[k - 1] then
\t\t\tlocal bz = before.z or before.ground
\t\t\tshared[k - 1] = onLine(old, along, seg, pos, found + 1, (before.x + point.x) / 2, (before.y + point.y) / 2,
\t\t\t\tz and bz and (z + bz) / 2) ~= nil
\t\t\t-- and at the heights the old line has there, which the floor is judged by
\t\t\tfor _, end_ in ipairs({ { point, found, i, z }, { before, pos, seg, bz } }) do
\t\t\t\tlocal p, s, j, h = end_[1], end_[2], end_[3], end_[4]
\t\t\t\tlocal a, b = old[j], old[j + 1]
\t\t\t\tlocal az, cz = a and (a.z or a.ground), b and (b.z or b.ground)
\t\t\t\tif h and az and cz and along[j + 1] > along[j] then
\t\t\t\t\tlocal t = max(0, min(1, (s - along[j]) / (along[j + 1] - along[j])))
\t\t\t\t\tshared[k - 1] = shared[k - 1] and math.abs(az + (cz - az) * t - h) <= 0.5
\t\t\t\tend
\t\t\tend
\t\t\tfor j = seg, i + 1 do
\t\t\t\tlocal h = old[j] and (old[j].z or old[j].ground)
\t\t\t\tif h and z and bz and along[j] >= pos - 0.1 and along[j] <= found + 0.1 and found > pos then
\t\t\t\t\tlocal t = max(0, min(1, (along[j] - pos) / (found - pos)))
\t\t\t\t\tshared[k - 1] = shared[k - 1] and math.abs(bz + (z - bz) * t - h) <= 0.5
\t\t\t\tend
\t\t\tend
\t\tend
\t\tif found then
\t\t\tat[k], seg, pos, gone = found, i, found, 0
\t\tend
\t\ttick()
\tend
\tat[#new] = at[#new] or along[#old]
\tlocal out, k, next_, allowed = { new[1] }, 1, 1, 0.001
\twhile k < #new do
\t\tif shared[k] then
\t\t\tout[#out + 1], k = new[k + 1], k + 1
\t\telse
\t\t\tlocal e = k + 1
\t\t\twhile e < #new and not (at[e] and shared[e]) do
\t\t\t\te = e + 1
\t\t\tend
\t\t\twhile next_ <= #old and along[next_] <= at[k] + 0.1 do
\t\t\t\tnext_ = next_ + 1
\t\t\tend
\t\t\tlocal was, is = { out[#out - 1] }, { out[#out - 1] }
\t\t\twas[#was + 1], is[#is + 1] = out[#out], out[#out]
\t\t\tlocal first = #was
\t\t\tfor i = next_, #old do
\t\t\t\tif along[i] >= at[e] - 0.1 then
\t\t\t\t\tbreak
\t\t\t\tend
\t\t\t\twas[#was + 1] = old[i]
\t\t\tend
\t\t\twas[#was + 1] = new[e]
\t\t\tfor i = k + 1, e do
\t\t\t\tis[#is + 1] = new[i]
\t\t\tend
\t\t\twas[#was + 1], is[#is + 1] = new[e + 1], new[e + 1]
\t\t\tlocal last, spots = new[e + 1] and #was - 1 or #was, {}
\t\t\tlocal keep, stop = is, e - k + first
\t\t\tlocal fine, extra = noWorse(st, was, is, spots)
\t\t\tif not fine then
\t\t\t\tkeep, stop = was, last
\t\t\t\t-- centred once more on its own, leaving alone where it did harm: one bad spot need not cost a whole pier
\t\t\t\t-- its middle
\t\t\t\tlocal span, mask = { unpack(was, first, last) }, {}
\t\t\t\tfor _ = 1, 2 do
\t\t\t\t\tlocal middle = #spots > 0 and again(span, mask, spots)
\t\t\t\t\tif not middle then
\t\t\t\t\t\tbreak
\t\t\t\t\tend
\t\t\t\t\tlocal try = { unpack(was, 1, first - 1) }
\t\t\t\t\tfor _, point in ipairs(middle) do
\t\t\t\t\t\ttry[#try + 1] = point
\t\t\t\t\tend
\t\t\t\t\tlocal past = #try
\t\t\t\t\ttry[#try + 1] = new[e + 1]
\t\t\t\t\tspots = {}
\t\t\t\t\tfine, extra = noWorse(st, was, try, spots)
\t\t\t\t\tif fine then
\t\t\t\t\t\tkeep, stop = try, past
\t\t\t\t\t\tbreak
\t\t\t\t\tend
\t\t\t\tend
\t\t\tend
\t\t\tallowed = allowed + (fine and extra or 0)
\t\t\tfor i = first + 1, stop do
\t\t\t\tout[#out + 1] = keep[i]
\t\t\tend
\t\t\tk = e
\t\tend
\tend
\tlocal turn, zigzags, joints = crooked(old)
\tlocal t, z, j = crooked(out)
\tif t > turn + allowed or z > zigzags or z + j > zigzags + joints then
\t\treturn old
\tend
\treturn out
end

-- Sliced A* and refinement share scratch trees; splitting adds hot-path calls and upvalues
local function run(map, from, to, waterCost, costOnly, hz, job)
\tif hz and hz.ConnectorWalk and hz.ConnectorWalk(from, to) then
\t\thz = Unhazarded(hz)
\tend
"""),
        ("""local function runMany(map, from, targets, waterCost, reverse, job, hz)
""", """local function runMany(map, from, targets, waterCost, reverse, job, hz)
\thz = Unroaded(hz)
"""),
        # A yard off the road costs three, so an estimate of one a yard spreads the search over the whole region. A higher
        # one can miss the best walk, and over a short distance it did, cutting over grass between two streets.
        ("""\t\tlocal margin = SNAP * SQRT2 * cs
""", """\t\tlocal margin = SNAP * SQRT2 * cs
"""),
        ("""\t\t\treturn max(0, gap - margin) * lower
""", """\t\t\treturn max(0, gap - margin) * lower
"""),
        # The line's first and last stretch is held near the road as the rest is (see PathGrid.lua). By the share of
        # painted cells it was refused, and the walk began by stepping back to the middle of its own cell.
        ("""\t\tP.distance, P.field, P.r, P.roadFactor = {}, {}, {}, offroad
""", """\t\tP.distance, P.field, P.r, P.roadFactor = {}, {}, {}, offroad
\t\tP.near = Prefer.near(map, from, to) / cs
"""),
        ("""\tlocal function roadClear(ax, ay, bx, by, first, last, length, field)
\t\tlocal distance, off = P.distance, P.field
\t\treturn not distance
\t\t\tor not off
\t\t\tor Grid.roadClear(
\t\t\t\tst,
\t\t\t\tax,
\t\t\t\tay,
\t\t\t\tbx,
\t\t\t\tby,
\t\t\t\tlength + distance[last] - distance[first],
\t\t\t\tfield + off[last] - off[first],
\t\t\t\tP.fieldShare or 0
\t\t\t)
\tend
""", """\tlocal function roadClear(ax, ay, bx, by, first, last)
\t\treturn not P.r or Prefer.along(P, ax, ay, bx, by, first, last)
\tend
"""),
        # A road walk is only drawn while it is at most ROAD_STRETCH times the plain one, so nothing longer is searched.
        ("""\t\tlocal function relax(v, gv, rv, fromNode)
""", """\t\tlocal function relax(v, gv, rv, fromNode)
"""),
        ("""local function start(job)
""", """-- Whether the road walk meets a hostile town or a high zone that none of the others meets.
local function Strays(hz, road, ...)
\tlocal function met(points)
\t\tlocal notes = {}
\t\tfor first = 1, ns.Hazards and #points - 1 or 0, 8 do -- a few points at a time, as a long walk is many yards to look at
\t\t\tlocal piece = { unpack(points, first, math.min(first + 8, #points)) }
\t\t\tfor _, note in ipairs(ns.Hazards.Notes(hz, { from = piece[1], to = piece[1] }, piece) or {}) do
\t\t\t\tnotes[#notes + 1] = note
\t\t\tend
\t\t\tslice()
\t\tend
\t\treturn notes
\tend
\tlocal allowed = {}
\tfor _, other in ipairs({ ... }) do
\t\tfor _, note in ipairs(met(other)) do
\t\t\tallowed[note] = true
\t\tend
\tend
\tfor _, note in ipairs(met(road)) do
\t\tif not allowed[note] then
\t\t\treturn true
\t\tend
\tend
\treturn false
end

-- How many times as long as straight across a walk along the streets of a town may be: there is no rough ground in one to
-- be kept off.
local TOWN_STRETCH = 1.6

-- The walk to draw while roads are preferred: along them, unless that goes somewhere the walk across country does not.
local function AlongRoads(job)
\tlocal hz = job.hazards
\tlocal long = ns.LongSwimming and ns.LongSwimming()
\tlocal town = TownOf(job.map, job.from, job.to)
\tlocal stretch = town and (town.stretch or TOWN_STRETCH)
\tlocal direct = sqrt((job.from.x - job.to.x) ^ 2 + (job.from.y - job.to.y) ^ 2)
\tlocal plain, plainCost
\t-- Asked before a road walk is drawn, which is most of the work.
\tfunction job.across(road, cost)
\t\tlocal first, last = road[1], road[#road]
\t\t-- what is met at either end, every walk meets
\t\tif not long and not Strays(hz, road, { first, first }, { last, last }) then
\t\t\tif not stretch or cost <= direct * stretch then
\t\t\t\treturn false
\t\t\tend
\t\t\t-- how long the other walk is does not take the walk itself
\t\t\tplainCost = plainCost or run(job.map, job.from, job.to, job.waterCost, true, Unroaded(hz), job)
\t\t\treturn plainCost ~= nil and cost > plainCost * stretch
\t\tend
\t\tif not plain then
\t\t\tjob.bare = true
\t\t\tplain, plainCost = run(job.map, job.from, job.to, job.waterCost, false, Unroaded(hz), job)
\t\t\tjob.bare = nil
\t\tend
\t\t-- with long swims asked for, a road walk does not take the place of a swim
\t\treturn plain
\t\t\tand (
\t\t\t\tstretch and cost > plainCost * stretch
\t\t\t\tor Strays(hz, road, plain)
\t\t\t\tor long and (plain.wet or 0) > (road.wet or 0) + 100
\t\t\t)
\tend
\tlocal road, cost = run(job.map, job.from, job.to, job.waterCost, false, hz, job)
\tjob.across = nil
\tif cost == "across" then
\t\tjob.best, job.tries, job.same, job.vain, job.ground = nil, nil, nil, nil, nil
\t\treturn run(job.map, job.from, job.to, job.waterCost, false, Unroaded(hz), job)
\tend
\tslice(2) -- what is asked about a long walk as it is handed over takes a while, and all of it in one frame
\treturn road, cost
end

local function start(job)
"""),
        ("""\treturn run(job.map, job.from, job.to, job.waterCost, job.costOnly, job.hazards, job)
""", """\tif not job.costOnly and job.hazards and job.hazards.roads then
\t\treturn AlongRoads(job)
\tend
\treturn run(job.map, job.from, job.to, job.waterCost, job.costOnly, job.hazards, job)
"""),
        ("""\tshaped.wet, points = wetYards, shaped
""", """\t-- the middle of a copy of the line, rounded, or nil when nothing moves
\tlocal function middleOf(line, mask)
\t\tlocal copy = {}
\t\tfor i, point in ipairs(line) do
\t\t\tlocal own = {}
\t\t\tfor key, value in pairs(point) do
\t\t\t\town[key] = value
\t\t\tend
\t\t\town.sharp, own.arc = nil, nil
\t\t\tcopy[i] = own
\t\tend
\t\tlocal middle = centred(st, P, copy, mask)
\t\tif middle and Path.rounding ~= false then
\t\t\tmiddle = rounded(st, P, middle)
\t\tend
\t\treturn middle
\tend
\tlocal function again(span, mask, spots)
\t\tfor _, spot in ipairs(spots) do
\t\t\tmask[#mask + 1] = spot
\t\tend
\t\treturn middleOf(span, mask)
\tend
\t-- the next try at the same walk goes over much the same ground
\tlocal stuck, known = {}, job and job.ground or {}
\tknown.lost, known.hazards = {}, hz
\tif job then
\t\tjob.ground = known
\tend
\tlocal function dress(walk, centring, middle)
\t\tlocal plain = walk
\t\tif Path.rounding ~= false then
\t\t\twalk = rounded(st, P, walk)
\t\tend
\t\tif middle then
\t\t\twalk = choose(st, walk, middle, again)
\t\tend
\t\tif ns.Climb then
\t\t\tif centring then
\t\t\t\twalk = ns.Climb.Middle(st, walk)
\t\t\tend
\t\t\twalk, stuck = ns.Climb.Mend(st, walk, true, known)
\t\t\tif centring then
\t\t\t\twalk = ns.Climb.Middle(st, walk)
\t\t\tend
\t\t\tif Path.rounding ~= false then
\t\t\t\twalk = rounded(st, P, walk, true)
\t\t\tend
\t\t\tif #stuck > 0 then -- it may be the rounding, or the middle of a floor that is not one
\t\t\t\tlocal _, left = ns.Climb.Mend(st, plain, false, known, stuck)
\t\t\t\tif #left < #stuck then
\t\t\t\t\tlocal other, all = ns.Climb.Mend(st, plain, true, known)
\t\t\t\t\tif #all < #stuck then
\t\t\t\t\t\twalk, stuck = other, all
\t\t\t\t\tend
\t\t\t\tend
\t\t\tend
\t\tend
\t\twalk.wet = wetYards
\t\treturn walk
\tend
\tshaped.wet = wetYards
\tif job and job.bare then -- only looked at, not drawn
\t\treturn shaped, cost
\tend
\tif job and job.across and not job.best and job.across(shaped, cost) then
\t\treturn nil, "across" -- the one across country is to be drawn
\tend
\t-- A walk planned again is drawn only when the places nothing was found for on the last are mended on it.
\tlocal places = job and job.best and job.best.places
\tif places then
\t\tlocal line = Path.rounding ~= false and rounded(st, P, shaped) or shaped
\t\tstuck = select(2, ns.Climb.Mend(st, line, false, known, places))
\tend
\tif not places or #stuck < #places then
\t\tpoints = dress(shaped, false)
\tend
\t-- What is centred is mended elsewhere too, so each stretch is judged against the one it replaces. The plain line comes
\t-- first: what mending it takes is then the same with centring and without.
\tlocal function middled()
\t\tlocal moved = Path.centring ~= false and middleOf(shaped, {})
\t\tif Path.centring == false or not moved and not (ns.Climb and ns.Climb.Middle(st, points) ~= points) then
\t\t\treturn points, stuck
\t\tend
\t\tlocal plain = stuck
\t\tlocal middle = dress(shaped, true, moved)
\t\tif #stuck < #plain then
\t\t\treturn middle, stuck
\t\telseif #stuck > #plain then
\t\t\treturn points, plain
\t\tend
\t\tlocal both = choose(st, points, middle, function() end)
\t\tif Path.rounding ~= false then
\t\t\tboth = rounded(st, P, both, true) -- where the two were joined
\t\t\tboth.wet = wetYards
\t\tend
\t\treturn both, plain
\tend
\t-- Where no line could be drawn over the ground, the step the walk takes there is one nobody can take: it is planned
\t-- once more without it. The best walk found is kept, and only that one is centred.
\tif job and #stuck > 0 then
\t\tjob.same = (job.same or 0) + 1
\t\tif not job.best or #stuck < job.best.stuck then
\t\t\tif job.best and job.across and job.across(shaped, cost) then
\t\t\t\treturn nil, "across" -- the one across country is to be drawn
\t\t\tend
\t\t\tjob.best, job.same, job.vain = { stuck = #stuck, places = stuck, middled = middled, cost = cost }, 0, {}
\t\tend
\t\tlocal news = false
\t\tfor _, place in ipairs(stuck) do
\t\t\tnews = ns.Climb.Avoid(st, P, place, job.vain) or news
\t\tend
\t\tjob.tries = (job.tries or 0) + 1
\t\tif news and job.tries < 8 and job.same < 2 and (known.spent or 0) < 2.5 * ns.Climb.PLENTY then
\t\t\treturn Prefer.run(map, from, to, waterCost, costOnly, hz, job)
\t\tend
\t\tns.Climb.Forget(job.vain)
\t\tpoints, cost = ns.Climb.Short(st, (job.best.middled())), job.best.cost
\telse
\t\tpoints, stuck = middled()
\tend
\tif job then
\t\tjob.best, job.tries, job.same, job.vain, job.ground = nil, nil, nil, nil, nil
\tend
"""),
        ("""-- One baked walk's cost for choosing a route and its real yards, blended between walking on water and swimming.
local function bakedWalk(ratios, at, swum, walked, blend, offroad, basis)
\tlocal choice = walked * roadChoice(ratios[at - 1], ratios[at], offroad, basis)
\tlocal real = walked * ratios[at]
\treturn choice + (swum * roadChoice(ratios[at - 3], ratios[at - 2], offroad, basis) - choice) * blend,
\t\treal + (swum * ratios[at - 2] - real) * blend
end
-- An edge's cost for choosing a route and its real yards: the walk the player's preference makes cheapest of the one
-- baked at the default, the one strong offers above it, and below it the edge itself, off the road all the way.
local function edgeRoad(ratios, strong, edge, swum, walked, blend, offroad)
\tlocal at = edge * 4
\tlocal choice, real = bakedWalk(ratios, at, swum, walked, blend, offroad, OFFROAD)
\tif strong and strong[at] then
\t\tlocal strongChoice, strongReal = bakedWalk(strong, at, swum, walked, blend, offroad, ROAD_MAX)
\t\tif strongChoice < choice then
\t\t\treturn strongChoice, strongReal
\t\tend
\telseif offroad < OFFROAD then
\t\tlocal yards = walked + (swum - walked) * blend
\t\tif yards * offroad < choice then
\t\t\treturn yards * offroad, yards
\t\tend
\tend
\treturn choice, real
end
""",
         """-- Real yards say how many steps nobody can take they go over: each adds WALLED to them. For the way of travel each counts
-- as DELAY yards; a walk that is drawn has its own length.
local WALLED, DELAY = 1000000, 200
-- the yards, with what the steps take if counted is set, and the number of those
local function unwalled(real, counted)
\tlocal walls = math.floor(real / WALLED)
\treturn real - walls * (WALLED - (counted and DELAY or 0)), walls
end

-- An edge's cost for choosing a route and its real yards.
local function edgeRoad(ratios, edge, swum, walked, blend)
\tlocal at = edge * 4
\tlocal wet, dry, wetReal, dryReal = ratios[at - 3], ratios[at - 1], swum * ratios[at - 2], walked * ratios[at]
\tlocal wall = ns.Climb and ns.Climb.WALL or 0
\t-- below nothing is a number of steps nobody can take, over ground priced as rough
\tif wet < 0 then
\t\twet, wetReal = swum * 4 - wet * wall, wetReal - wet * WALLED
\telse
\t\twet = swum * wet
\tend
\tif dry < 0 then
\t\tdry, dryReal = walked * 4 - dry * wall, dryReal - dry * WALLED
\telse
\t\tdry = walked * dry
\tend
\treturn dry + (wet - dry) * blend, dryReal + (wetReal - dryReal) * blend
end
"""),
        ("""\tlocal roadExtra = offroad - 1
\ttree.gen""",
         """\tlocal roadExtra = offroad - 1
\tlocal climb = ns.Climb and ns.Climb.Of(st.map, k)
\ttree.gen"""),
        ("""\tif costOnly then
\t\treturn cost
\tend
""",
         """\tcost = Prefer.unwalled(cost, costOnly)
\tif costOnly then
\t\treturn cost
\tend
"""),
        ("""\t\t\tif cost > realCost * charged and realCost > 0 then
\t\t\t\tcharged = cost / realCost
\t\t\tend
\t\t\tpush(cost, id)
""",
         """\t\t\tpush(cost, id)
\t\t\tif job then
\t\t\t\tapart(push, unwalled(realCost, true), id)
\t\t\tend
"""),
        ("""\t-- The most any entrance reached so far was charged over its real yards, for roads and hazards: the frontier's cost
\t-- divided by it bounds the real yards of every target still unsettled.
\tlocal charged = 1
""",
         """\t-- The frontier once more, by its real yards. The way to any target still unsettled goes over the frontier, and its
\t-- yards only grow, so the fewest there bound them all, whatever hills and roads made each cost.
\tlocal yardKeys, yardValues, yardSize = {}, {}, 0
\tlocal function apart(act, yards, id)
\t\tlocal keys, values, size = hk, hv, hn
\t\thk, hv, hn = yardKeys, yardValues, yardSize
\t\tact(yards, id)
\t\tyardKeys, yardValues, yardSize = hk, hv, hn
\t\thk, hv, hn = keys, values, size
\tend
"""),
        ("""\t\t\tjob.radius = hk[1] / charged
""",
         """\t\t\tnearer()
"""),
        ("""\t\t\tjob.radius = hn > 0 and hk[1] / charged or huge
""",
         """\t\t\tnearer()
"""),
        ("""\tlocal function prepare(k)
\t\tlocal list""",
         """\tlocal function nearer()
\t\t-- What was reached cheaper since, or gone on from, is not on the frontier. Thousands of those can come up at once:
\t\t-- the rest is left for the next time, as with them the bound is only lower than it could be.
\t\tfor _ = 1, 50 do
\t\t\tif yardSize == 0 then
\t\t\t\tbreak
\t\t\tend
\t\t\tlocal id = yardValues[1]
\t\t\tif not closed[id] and unwalled(real[id], true) == yardKeys[1] then
\t\t\t\tbreak
\t\t\tend
\t\t\tapart(pop)
\t\tend
\t\tjob.radius = yardSize > 0 and yardKeys[1] or huge
\tend
\tlocal function prepare(k)
\t\tlocal list"""),
        ("""\t\t\t\tcosts[-u], left = real[u], left - 1
""",
         """\t\t\t\tcosts[-u], left = unwalled(real[u], true), left - 1
"""),
        ("""\tlocal strongRoads = roadsOn and offroad > OFFROAD

\tlocal S, G""",
         """
\tlocal S, G"""),
        ("""\t\t\t\tpush(gv + (v == GOAL and 0 or h(v)), v)
\t\t\tend
\t\tend
\t\tfor id, distance in pairs(source) do""",
         """\t\t\t\tpush(gv + (v == GOAL and 0 or h(v) * eager), v)
\t\t\tend
\t\tend
\t\tfor id, distance in pairs(source) do"""),
        ("""\t\tlocal function relax(v, gv, rv, fromNode)
\t\t\tif stamp[v]""",
         """\t\t-- A goal up on a rock costs what no walk is worth, and the search for it goes over half the continent. The
\t\t-- longer one takes, the more it heads for the goal.
\t\tlocal eager, patience = 1, 3000
\t\tlocal function hurry()
\t\t\teager, patience = eager * 4, 3000
\t\t\tlocal size, waiting = hn, hv
\t\t\thk, hv, hn = {}, {}, 0
\t\t\tfor i = 1, size do
\t\t\t\tlocal v = waiting[i]
\t\t\t\tif closed[v] ~= gen then
\t\t\t\t\tpush(g[v] + (v == GOAL and 0 or h(v) * eager), v)
\t\t\t\tend
\t\t\tend
\t\tend
\t\tlocal function relax(v, gv, rv, fromNode)
\t\t\tif stamp[v]"""),
        ("""\t\t\t\tgu, ru = g[u], distances[u]
\t\t\t\tif target[u] then""",
         """\t\t\t\tpatience = patience - 1
\t\t\t\tif patience == 0 then
\t\t\t\t\thurry()
\t\t\t\tend
\t\t\t\tgu, ru = g[u], distances[u]
\t\t\t\tif target[u] then"""),
        ("""\t\t\t\tlocal adj = adjacent(st, u, roadsOn == true)
\t\t\t\tlocal ratios = roadsOn and Grid.roadEdges(st, u) or nil
\t\t\t\tlocal strong = strongRoads and Grid.roadEdges(st, u, true) or nil
\t\t\t\tlocal falling = falls and falls[u]
""",
         """\t\t\t\tlocal adj = adjacent(st, u, true)
\t\t\t\tlocal ratios = Grid.roadEdges(st, u, roadsOn)
"""),
        ("""\t\t\t\t\t\tlocal yards = adj[e + 2] + (adj[e + 1] - adj[e + 2]) * blend
\t\t\t\t\t\tlocal factor = hz and hazard(st, hz, u, v) or 1
\t\t\t\t\t\tif ratios then
\t\t\t\t\t\t\tlocal choice, yardsOnRoad =
\t\t\t\t\t\t\t\tedgeRoad(ratios, strong, (e + 2) / 3, adj[e + 1], adj[e + 2], blend, offroad)
\t\t\t\t\t\t\trelax(v, gu + choice * factor + (falling and falling[v] or 0), ru + yardsOnRoad, u)
\t\t\t\t\t\telse
\t\t\t\t\t\t\trelax(v, gu + yards * factor + (falling and falling[v] or 0), ru + yards, u)
\t\t\t\t\t\tend
""",
         """\t\t\t\t\t\tlocal factor = hz and hazard(st, hz, u, v) or 1
\t\t\t\t\t\tlocal choice, yards = edgeRoad(ratios, (e + 2) / 3, adj[e + 1], adj[e + 2], blend)
\t\t\t\t\t\trelax(v, gu + choice * factor, ru + yards, u)
"""),
        ("""\thz = Unroaded(hz)
\tlocal costs = job and job.costs or {}""",
         """\tlocal costs = job and job.costs or {}"""),
        ("""\tlocal offroad = hz and hz.roadFactor or OFFROAD
\tlocal strongRoads = roadsOn and offroad > OFFROAD
\tlocal starts, source, sourceReal, _, sourceIn""",
         """\tlocal starts, source, sourceReal, _, sourceIn"""),
        ("""\t\t\t\tlocal adj = reverse and preceding(st, u, roadsOn == true) or adjacent(st, u, roadsOn == true)
\t\t\t\t-- a reverse search over format 2 walks the edges into u, whose ratios are their sources' outbound ones;
\t\t\t\t-- format 1's symmetric graph keeps the outbound list as it shipped
\t\t\t\tlocal ratios, strong
\t\t\t\tif roadsOn then
\t\t\t\t\tif reverse and st.fmt >= 2 then
\t\t\t\t\t\tratios = Grid.roadEdgesIn(st, u)
\t\t\t\t\t\tstrong = strongRoads and Grid.roadEdgesIn(st, u, true) or nil
\t\t\t\t\telse
\t\t\t\t\t\tratios = Grid.roadEdges(st, u)
\t\t\t\t\t\tstrong = strongRoads and Grid.roadEdges(st, u, true) or nil
\t\t\t\t\tend
\t\t\t\tend
""",
         """\t\t\t\tlocal adj = reverse and preceding(st, u, true) or adjacent(st, u, true)
\t\t\t\t-- a reverse search over format 2 walks the edges into u, whose ratios are their sources' outbound ones;
\t\t\t\t-- format 1's symmetric graph keeps the outbound list as it shipped
\t\t\t\tlocal ratios = reverse and st.fmt >= 2 and Grid.roadEdgesIn(st, u, roadsOn) or Grid.roadEdges(st, u, roadsOn)
"""),
        ("""\t\t\t\t\t\tlocal yards = adj[e + 2] + (adj[e + 1] - adj[e + 2]) * blend
\t\t\t\t\t\tlocal factor = hz and hazard(st, hz, u, v) or 1
\t\t\t\t\t\tif ratios then
\t\t\t\t\t\t\tlocal choice, yardsOnRoad =
\t\t\t\t\t\t\t\tedgeRoad(ratios, strong, (e + 2) / 3, adj[e + 1], adj[e + 2], blend, offroad)
\t\t\t\t\t\t\trelax(v, dist[u] + choice * factor, real[u] + yardsOnRoad)
\t\t\t\t\t\telse
\t\t\t\t\t\t\trelax(v, dist[u] + yards * factor, real[u] + yards)
\t\t\t\t\t\tend
""",
         """\t\t\t\t\t\tlocal factor = hz and hazard(st, hz, u, v) or 1
\t\t\t\t\t\tlocal choice, yards = edgeRoad(ratios, (e + 2) / 3, adj[e + 1], adj[e + 2], blend)
\t\t\t\t\t\trelax(v, dist[u] + choice * factor, real[u] + yards)
"""),
        ("""\tlocal flat, head, size = {}, {}, 0
\tlocal function add(from""",
         """\tlocal flat, head, size = {}, {}, 0
\tlocal climb = ns.Climb and ns.Climb.Of(st.map, k)
\tlocal function add(from"""),
        ("""\t\t\tv, step, wet, 1 + (offroad - 1) * (1 - (road[v] or road[base] or 0))
""",
         """\t\t\tv, step, wet, 1 + (offroad - 1) * (1 - (road and (road[v] or road[base]) or 0))
\t\tif climb then
\t\t\tflat[size] = flat[size] * ns.Climb.Ground(climb, v)
\t\t\tif length and bare > 0 then
\t\t\t\tlocal here = from < N and from or at[from + 1]
\t\t\t\tlocal dy = base % C - here % C
\t\t\t\tlocal d = DIRECTION[((base - here - dy) / C + 1) * 3 + dy + 1]
\t\t\t\tif d then
\t\t\t\t\tflat[size] = flat[size] + ns.Climb.Price(climb, from, v, d) / bare
\t\t\t\tend
\t\t\tend
\t\tend
\t\tif override then
\t\t\tlocal fall = z[from + 1] - z[i]
\t\t\tif fall > FALL and fall < NO_FALL then
\t\t\t\tflat[size] = flat[size] + FALL_PRICE / step
\t\t\tend
\t\tend
"""),
        ("""\t\tlocal step, wet
\t\tif override then
\t\t\tstep, wet = override, override
\t\telse
\t\t\tlocal bare = length * cs
""",
         """\t\tlocal step, wet, bare
\t\tif override then
\t\t\tstep, wet = override, override
\t\telse
\t\t\tbare = length * cs
"""),
        ("""\tlocal function ratioQ(value, limit)
\t\treturn floor((min(max(value, 1), limit) - 1) / (limit - 1) * 63 + 0.5)
\tend
""",
         """\tlocal most, wall = math.log(Grid.RATIO_MAX), ns.Climb and ns.Climb.WALL or huge
\tlocal function ratioQ(value)
\t\treturn floor(math.log(min(max(value, 1), Grid.RATIO_MAX)) / most * 55 + 0.5)
\tend
\tlocal OFF = ratioQ(ROAD_MAX)
"""),
        ("""\t\tif not (tree and target) or yards == 0 or not reached(tree, target) then
\t\t\treturn 63, 0
\t\tend
\t\treturn ratioQ(tree.g[target + 1] / yards, limit), ratioQ(tree.r[target + 1] / yards, limit)
""",
         """\t\tif not (tree and target) or yards == 0 or not reached(tree, target) then
\t\t\treturn ratioQ(limit), 0
\t\tend
\t\tlocal choice, real = tree.g[target + 1], ratioQ(tree.r[target + 1] / yards)
\t\tif choice >= wall then
\t\t\treturn 55 + min(8, floor(choice / wall)), real
\t\tend
\t\treturn ratioQ(choice / yards), real
"""),
        ("""\t-- A step across the border, by the paint it lands on.
\tlocal function crossingQ(coverage, yards, limit)
\t\treturn yards == 0 and 63 or ratioQ(1 + (limit - 1) * (1 - coverage), limit), 0
\tend
\t-- Whether the 1.5 walk repriced at ROAD_MAX is within one quantisation step of the walk chosen there.
\tlocal function served(choiceQ, realQ, strongQ)
\t\tlocal real = 1 + realQ / 63 * (OFFROAD - 1)
\t\tlocal choice = 1 + choiceQ / 63 * (OFFROAD - 1)
\t\treturn roadChoice(choice, real, ROAD_MAX, OFFROAD) <= 1 + (strongQ + 1) / 63 * (ROAD_MAX - 1)
\tend
""",
         """\t-- A step across the border, by the paint it lands on and the ground it goes over.
\tlocal function crossingQ(coverage, yards, limit, u, v, from, to)
\t\tlocal ratio = 1 + (limit - 1) * (1 - coverage)
\t\tif ns.Climb and from and to and yards > 0 then
\t\t\tlocal ku, kv = floor(u / 4096), floor(v / 4096)
\t\t\tlocal here, there = ns.Climb.Of(st.map, ku), ns.Climb.Of(st.map, kv)
\t\t\tif there then
\t\t\t\tratio = ratio * ns.Climb.Ground(there, to)
\t\t\tend
\t\t\tlocal C, a, b = st.C, cellOf(st, ku, from), cellOf(st, kv, to)
\t\t\tlocal dx = floor(kv / st.ny) * C + floor(b / C) - floor(ku / st.ny) * C - floor(a / C)
\t\t\tlocal dy = kv % st.ny * C + b % C - ku % st.ny * C - a % C
\t\t\tlocal d = abs(dx) <= 1 and abs(dy) <= 1 and DIRECTION[(dx + 1) * 3 + dy + 1]
\t\t\tlocal price = d and ns.Climb.Price(here, from, to, d, there) or 0
\t\t\tif price >= wall then
\t\t\t\treturn 56, 0
\t\t\tend
\t\t\tratio = ratio + price / yards
\t\tend
\t\treturn ratioQ(ratio), 0
\tend
"""),
        ("""\t\t\tif road then
\t\t\t\tflat, head""",
         """\t\t\tlocal climb = ns.Climb and ns.Climb.Of(st.map, k)
\t\t\tif road or climb then
\t\t\t\tflat, head"""),
        ("""\t\t\t\tif road and uNode then
""",
         """\t\t\t\tif flat and uNode then
"""),
        ("""\t\t\t\t\t\tlocal other = Grid.roads(st, otherK)
\t\t\t\t\t\tlocal landing = other and nodeAt(v)
\t\t\t\t\t\tlocal coverage = landing and Grid.roadNode(st, otherK, landing) or 0
\t\t\t\t\t\tq1, q2 = crossingQ(coverage, c1, OFFROAD)
\t\t\t\t\t\tq3, q4 = crossingQ(coverage, c2, OFFROAD)
\t\t\t\t\t\ts1, s2 = crossingQ(coverage, c1, ROAD_MAX)
\t\t\t\t\t\ts3, s4 = crossingQ(coverage, c2, ROAD_MAX)
""",
         """\t\t\t\t\t\tlocal other = Grid.roads(st, otherK)
\t\t\t\t\t\tlocal landing = (other or ns.Climb) and nodeAt(v)
\t\t\t\t\t\tlocal coverage = other and landing and Grid.roadNode(st, otherK, landing) or 0
\t\t\t\t\t\tq1, q2 = crossingQ(coverage, c1, 1, u, v, uNode, landing)
\t\t\t\t\t\tq3, q4 = crossingQ(coverage, c2, 1, u, v, uNode, landing)
\t\t\t\t\t\ts1, s2 = crossingQ(coverage, c1, ROAD_MAX, u, v, uNode, landing)
\t\t\t\t\t\ts3, s4 = crossingQ(coverage, c2, ROAD_MAX, u, v, uNode, landing)
"""),
        ("""\t\t\t\t\tput(plain, q1 == 63 and q2 == 0 and q3 == 63 and q4 == 0, q1, q2, q3, q4)
\t\t\t\t\tput(strong, served(q1, q2, s1) and served(q3, q4, s3), s1, s2, s3, s4)
""",
         """\t\t\t\t\tput(plain, q1 == 0 and q2 == 0 and q3 == 0 and q4 == 0, q1, q2, q3, q4)
\t\t\t\t\tput(strong, s1 == OFF and s2 == 0 and s3 == OFF and s4 == 0, s1, s2, s3, s4)
"""),
        ("""flat, head = bakeEdges(st, k, road, OFFROAD)""",
         """flat, head = bakeEdges(st, k, road, 1)"""),
        ("""\t\t\t\t\t\tq1, q2 = insideQ(dry, target, c1, OFFROAD)
\t\t\t\t\t\tq3, q4 = insideQ(wetTree, target, c2, OFFROAD)
""",
         """\t\t\t\t\t\tq1, q2 = insideQ(dry, target, c1, 1)
\t\t\t\t\t\tq3, q4 = insideQ(wetTree, target, c2, 1)
"""),
        ("""local opposite = Grid.OPPOSITE
""",
         """local opposite, DIRECTION = Grid.OPPOSITE, Grid.DIRECTION
"""),
        ("""-- The ratios contain both a preference cost and the real cost of the walk baked at basis. Their difference is the
-- off-road part times (basis - 1). Reweight that part only; ETA keeps the real ratio.
local function roadChoice(choice, real, factor, basis)
\tif factor == basis then
\t\treturn choice -- keep the existing default's arithmetic exactly
\tend
\treturn real + (choice - real) * (factor - 1) / (basis - 1)
end
""",
         """"""),
        ("""-- entrance costs merged by minimum and, per entrance,""",
         """-- entrance costs merged by minimum (a surface the point is hardly on, ELSEWHERE dearer) and, per entrance,"""),
        ("""local function connectPoint(st, swim, k, node, point, roadsOn, hz, inbound)
\tlocal nodes = surfaces(st, k, node, point)
""",
         """local ELSEWHERE = 5000
local function connectPoint(st, swim, k, node, point, roadsOn, hz, inbound)
\tlocal nodes = surfaces(st, k, node, point)
\t-- In the open there is one height to stand at, and what is another in the walking map is up a face or down one: the
\t-- way goes there only where there is none to the right one.
\tlocal open = not point.z and #nodes > 1 and ns.Climb and ns.Climb.Open(st.map, point.x, point.y)
\tlocal aside = {}
\tfor _, n in ipairs(open and nodes or {}) do
\t\taside[n] = math.abs(st.z[k][n + 1] - open) > 4
\tend
"""),
        ("""\t\tlocal ownOffset, ownRealOffset = connector(st, swim, k, start, point, roadsOn, hz)
""",
         """\t\tlocal ownOffset, ownRealOffset = connector(st, swim, k, start, point, roadsOn, hz)
\t\tif aside[start] then
\t\t\townOffset = ownOffset + ELSEWHERE
\t\tend
"""),
        ("""\tlocal yardKeys, yardValues, yardSize = {}, {}, 0
""",
         """\tlocal yardKeys, yardValues, yardSize = {}, {}, 0
\t-- where each entrance of it is, and the one just gone on from while its edges are still to come
\tlocal atX, atY, open = {}, {}, nil
"""),
        ("""\t\tjob.radius = yardSize > 0 and yardKeys[1] or huge
\tend
""",
         """\t\tjob.radius = yardSize > 0 and yardKeys[1] or huge
\tend
\t-- The fewest yards a walk to or from target i can still have: over the frontier, and from there straight on.
\t-- `radius` alone waits for the last hillside behind you, which leads nowhere near it.
\tlocal function bound(i)
\t\tif open == nil then
\t\t\treturn 0
\t\tend
\t\tlocal goal, least = targets[i], huge
\t\tlocal gx, gy, cs = goal.x, goal.y, st.cs
\t\tlocal slack, lower = (4 * SNAP + 3) * SQRT2 * cs, max(0, 1 - 0.5 / cs)
\t\tlocal function over(id, yards)
\t\t\tlocal x = atX[id]
\t\t\tif x then
\t\t\t\tlocal dx, dy = abs(x - gx), abs(atY[id] - gy)
\t\t\t\tyards = yards + max(0, (dx > dy and dx + (SQRT2 - 1) * dy or dy + (SQRT2 - 1) * dx) - slack) * lower
\t\t\telseif id < 0 and id ~= -i then
\t\t\t\treturn
\t\t\tend
\t\t\tif yards < least then
\t\t\t\tleast = yards
\t\t\tend
\t\tend
\t\tif open then
\t\t\tover(open, unwalled(real[open], true))
\t\tend
\t\t-- down the heap, and no further where the yards alone are more than the least so far
\t\tlocal waiting, size, looked = { 1 }, 1, 0
\t\twhile size > 0 do
\t\t\tlocal n = waiting[size]
\t\t\tsize = size - 1
\t\t\tlooked = looked + 1
\t\t\tif looked % 64 == 0 then
\t\t\t\tslice() -- a frontier has thousands, and a plan asks for many targets; the search itself waits meanwhile
\t\t\tend
\t\t\tif n <= yardSize and yardKeys[n] < least then
\t\t\t\tlocal id = yardValues[n]
\t\t\t\tif not closed[id] then
\t\t\t\t\tover(id, unwalled(real[id], true))
\t\t\t\tend
\t\t\t\twaiting[size + 1], waiting[size + 2] = 2 * n + 1, 2 * n
\t\t\t\tsize = size + 2
\t\t\tend
\t\tend
\t\treturn least
\tend
\tif job then
\t\tjob.Bound = bound
\tend
"""),
        ("""\tfor id, cost in pairs(seed) do
\t\trelax(id, cost, seedReal[id])
\tend
\tlocal u
""",
         """\tfor id, cost in pairs(seed) do
\t\tif job then
\t\t\tatX[id], atY[id] = nodeXY(st, id)
\t\tend
\t\trelax(id, cost, seedReal[id])
\tend
\topen = false
\tlocal u
"""),
        ("""\t\t\tclosed[u] = true
\t\t\tif u < 0 then
""",
         """\t\t\tclosed[u], open = true, u
\t\t\tif u < 0 then
"""),
        ("""\t\t\t\t\t\tlocal choice, yards = edgeRoad(ratios, (e + 2) / 3, adj[e + 1], adj[e + 2], blend)
\t\t\t\t\t\trelax(v, dist[u] + choice * factor, real[u] + yards)
""",
         """\t\t\t\t\t\tlocal choice, yards = edgeRoad(ratios, (e + 2) / 3, adj[e + 1], adj[e + 2], blend)
\t\t\t\t\t\tif job and not atX[v] then
\t\t\t\t\t\t\t-- an edge to another cluster is one step over its border, and that one need not be loaded for this
\t\t\t\t\t\t\tif floor(v / 4096) == k then
\t\t\t\t\t\t\t\tatX[v], atY[v] = nodeXY(st, v)
\t\t\t\t\t\t\telse
\t\t\t\t\t\t\t\tatX[v], atY[v] = atX[u], atY[u]
\t\t\t\t\t\t\tend
\t\t\t\t\t\tend
\t\t\t\t\t\trelax(v, dist[u] + choice * factor, real[u] + yards)
"""),
        ("""\t\tif job then
\t\t\tnearer()
\t\tend
\t\texpanded()
\tend
\t-- A reverse frontier spent""",
         """\t\topen = false
\t\tif job then
\t\t\tnearer()
\t\tend
\t\texpanded()
\tend
\t-- A reverse frontier spent"""),
    ),
    # A long road walk can take seconds longer to find than a plain one. The first route shows the plain walk, and is
    # redrawn along the road when that one lands.
}

# Order matters: the second rule acts on the result of the first.
RENAMES = (
    ("ShortestPathForever", "NaviEngine"),
    ("NaviEnginePathData", "NaviPathData"),
    ("ForeverCore", "NaviHost"),
)
# The engine keeps a table of its own, apart from the addon's.
NAMESPACE = re.compile(r"^local (?:ns = select\(2, \.\.\.\)|_, ns = \.\.\.)$", re.MULTILINE)


def git(source, *args):
    return subprocess.run(["git", "-C", str(source), *args], check=True, capture_output=True).stdout


def takes(path):
    """Whether this upstream file goes into the main addon."""
    folder, _, name = path.partition("/")
    stem, dot, suffix = name.rpartition(".")
    if not dot or suffix != "lua" or "/" in name:
        return False
    if folder == "Locales":
        return stem == "enUS"
    if folder == "Core":
        return stem in CORE
    if folder == "Data":
        return stem not in LEFT_DATA
    if folder == "Journey":
        return stem in JOURNEY
    return folder in ("Routing", "Transport")


def convert(data):
    text = data.decode("utf-8")
    for old, new in RENAMES:
        text = text.replace(old, new)
    return NAMESPACE.sub("local ns = NaviPathData.ns", text).encode("utf-8")


def patch(path, data):
    for old, new in PATCHES.get(path, ()):
        count = data.count(old.encode("utf-8"))
        if count != 1:
            sys.exit(f"{path}: found this text {count} times, not once:\n{old}")
        data = data.replace(old.encode("utf-8"), new.encode("utf-8"))
    return data


def zone_lookup(zone_cells, map_id):
    """The zone at a world point, from Data/ZoneCells.lua as the engine reads it."""
    found = re.search(rb"\[%d\] = \{ i0 = (-?\d+), j0 = (-?\d+), columns = \{(.*?)\}" % map_id, zone_cells, re.DOTALL)
    if not found:
        sys.exit(f"Data/ZoneCells.lua has no map {map_id}")
    i0, j0 = int(found[1]), int(found[2])
    columns = []
    for runs in re.findall(rb'"([^"]*)"', found[3]):
        numbers = [int(n) for n in runs.split()]
        columns.append([zone for zone, count in zip(numbers[::2], numbers[1::2]) for _ in range(count)])

    def zone(x, y):
        i, j = int(x // ZONE_SQUARE) - i0, int(y // ZONE_SQUARE) - j0
        return columns[i][j] if 0 <= i < len(columns) and 0 <= j < len(columns[i]) else 0

    return zone


def lie(nav):
    """How a walking map's clusters lie: the numbers of the first, how many there are in a column, cells a side"""
    grid = [re.search(rb"\b%s = (-?\d+)," % name, nav) for name in (b"cx0", b"cy0", b"ny", b"cells")]
    if not all(grid):
        sys.exit("the walking map does not say how its clusters lie")
    return (int(found[1]) for found in grid)


def add_paths(cells, paths, navs):
    """Data/RoadCells.lua with the cells of tools/paths.txt (see tools/import_paths.py) road in full"""
    for map_id, nav in navs.items():
        cx0, cy0, ny, side = lie(nav)
        roads = {}
        for line in paths.splitlines():
            number, x, *column = line.split()
            if number == str(map_id):
                cx, at = divmod(int(x) - cx0 * side, side)
                for y in map(int, column):
                    cy, off = divmod(y - cy0 * side, side)
                    roads.setdefault(cx * ny + cy, set()).add(at * side + off)
        head = b"\t[%d] = {\n" % map_id
        if not roads:
            continue
        if cells.count(head) != 1:
            sys.exit(f"Data/RoadCells.lua has no map {map_id}")
        start = cells.index(head) + len(head)
        end = cells.index(b"\n\t}", start) + 1
        lines = cells[start:end].splitlines(keepends=True)
        for k, on in roads.items():
            mine = b"\t\t[%d] = " % (k + 1)
            found = [i for i, line in enumerate(lines) if line.startswith(mine)]
            levels = [0] * side * side
            if found:
                runs, cell = lines[found[0]].split(b'"')[1], 0
                for i in range(0, len(runs), 3):
                    length = ALPHABET.index(runs[i]) * 64 + ALPHABET.index(runs[i + 1])
                    levels[cell:cell + length] = [ALPHABET.index(runs[i + 2])] * length
                    cell += length
            for cell in on:
                levels[cell] = 63
            runs = []  # [length, level]
            for level in levels:
                if runs and runs[-1][1] == level and runs[-1][0] < 4095:
                    runs[-1][0] += 1
                else:
                    runs.append([1, level])
            line = mine + b'"' + bytes(ALPHABET[v] for n, level in runs for v in (n // 64, n % 64, level)) + b'",\n'
            if found:
                lines[found[0]] = line
            else:
                lines.append(line)
        cells = cells[:start] + b"".join(lines) + cells[end:]
    return cells


def solid_roads(cells, zone_cells, nav):
    """Data/RoadCells.lua with each cell's coverage all or nothing, but for UPSTREAM_PAINT."""
    kept_map, kept_zone = UPSTREAM_PAINT
    zone_at = zone_lookup(zone_cells, kept_map)
    cx0, cy0, ny, side = lie(nav)
    yards = TILE / side

    def kept(k, cell):
        x = cx0 * TILE + (k // ny * side + cell // side + 0.5) * yards
        y = cy0 * TILE + (k % ny * side + cell % side + 0.5) * yards
        return zone_at(x, y) == kept_zone

    def solid(runs, k=None):
        if len(runs) % 3:
            sys.exit("Data/RoadCells.lua has a record that is not runs of three symbols")
        out, cell = [], 0  # [length, level]
        for i in range(0, len(runs), 3):
            length = ALPHABET.index(runs[i]) * 64 + ALPHABET.index(runs[i + 1])
            level = ALPHABET.index(runs[i + 2])
            full = 63 if level / 63 >= ROAD_PAINT else 0
            if k is None:
                out.append([length, full])
                continue
            for at in range(cell, cell + length):
                value = level if level and kept(k, at) else full
                if out and out[-1][1] == value and out[-1][0] < 4095:
                    out[-1][0] += 1
                else:
                    out.append([1, value])
            cell += length
        return bytes(ALPHABET[v] for length, level in out for v in (length // 64, length % 64, level))

    lines, map_id = [], None
    for line in cells.split(b"\n"):
        opened = re.fullmatch(rb"\t\[(\d+)\] = \{", line)
        if opened:
            map_id = int(opened[1])
        record = re.fullmatch(rb'(\t\t\[(\d+)\] = ")([^"]*)(",)', line)
        if record:
            k = int(record[2]) - 1
            line = record[1] + solid(record[3], k if map_id == kept_map else None) + record[4]
        elif b'= "' in line:
            sys.exit(f"Data/RoadCells.lua has a record laid out unexpectedly: {line[:80]!r}")
        lines.append(line)
    return b"\n".join(lines)


# The towns' streets. The road data changes in the towns marked decks (not Auberdine, where it moved the line nearer a
# pier's edge). Streets are followed over at most ROAD_STRETCH times the plain walk, or the town's own stretch: from
# Goldshire's east side to its west the street is 1.69 times as long. Upstream knows a capital's only from the trails
# players were recorded walking, which count a third, two thirds or whole by how many walked there, so the line wove
# between them. In town:
#   - where the terrain itself has the paving painted (paved), the paint is the street and a trail beside it, over
#     grass, counts a third. Elsewhere the trails are the streets and keep their levels, which holds a line to the middle
#   - a deck over water (bridge, pier, canal walk) is whole road, unless its recorded trail already says how much
#   - water is never road
#   - where a bridge rests on a pier (piers) there is no water under it, and that part is road as the rest of it is
# Boxes are world yards: map, then the south, east, north and west edges.
TOWNS = """
	{ "Stormwind", 0, -9180, 260, -8250, 1200, decks = true },
	{ "Ironforge", 0, -5150, -1400, -4550, -700, decks = true },
	{ "Undercity", 0, 1200, -20, 1950, 700, decks = true },
	{ "Orgrimmar", 1, 1350, -4850, 2100, -4100, decks = true },
	{ "Thunder Bluff", 1, -1450, -250, -950, 450, paved = true, decks = true },
	{ "Darnassus", 1, 9532, 1880, 10238, 2938, paved = true, decks = true },
	{ "Goldshire", 0, -9720, -220, -9200, 300, stretch = 1.75 },
	{ "Lakeshire", 0, -9560, -2510, -9040, -1990, decks = true, piers = true },
	{ "Astranaar", 1, 2530, -610, 3050, -90, decks = true },
	{ "Auberdine", 1, 6130, 260, 6650, 780 },
	{ "Crossroads", 1, -700, -2900, -180, -2380 },
"""
COVERAGE_PATCH = [
    ('''return function(Grid, map, trails)
	local st, coverage = Grid.State(map), {}''',
     '''local TOWNS = {''' + TOWNS + '''}

return function(Grid, map, trails)
	local st, coverage = Grid.State(map), {}
	-- the town a cell is in
	local function townOf(k, cell)
		local x = st.x0 + (math.floor(k / st.ny) * st.C + math.floor(cell / st.C) + 0.5) * st.cs
		local y = st.y0 + ((k % st.ny) * st.C + cell % st.C + 0.5) * st.cs
		for _, t in ipairs(TOWNS) do
			if t[2] == map and x >= t[3] and x <= t[5] and y >= t[4] and y <= t[6] then
				return t
			end
		end
	end
	-- Whether a deck over water runs on at height z within four cells of (x, y) both ways, along x or along y.
	local function between(x, y, z)
		local function deck(dx, dy)
			for i = 1, 4 do
				local k, cell = Grid.locate(st, x + i * dx, y + i * dy)
				local val = k and Grid.grid(st, k)
				local dry, wet, node = false, false, cell
				while val and node do
					local h = st.z[k][node + 1]
					dry = dry or val[node + 1] == 1 and math.abs(h - z) <= 3
					wet = wet or val[node + 1] == 2 and h < z - 3
					node = node == cell and st.at[k][-(cell + 1)] or node + 1
					if node and st.at[k][node + 1] ~= cell then
						node = nil
					end
				end
				if not dry then
					return false
				elseif wet then
					return true
				end
			end
			return false
		end
		return deck(st.cs, 0) and deck(-st.cs, 0) or deck(0, st.cs) and deck(0, -st.cs)
	end
	-- Every town cluster gets a record, trails or none, for its decks.
	local all = {}
	for cluster, trail in pairs(trails) do
		all[cluster] = trail
	end
	for _, t in ipairs(TOWNS) do
		if t[2] == map then
			local span = st.C * st.cs
			for cx = math.floor((t[3] - st.x0) / span), math.floor((t[5] - st.x0) / span) do
				for cy = math.floor((t[4] - st.y0) / span), math.floor((t[6] - st.y0) / span) do
					all[cx * st.ny + cy + 1] = all[cx * st.ny + cy + 1] or ""
				end
			end
		end
	end
	trails = all'''),
    ('''			local keys, records = {}, {}''',
     '''			local val, z = Grid.grid(st, k), st.z[k]
			for cell = 0, st.C * st.C - 1 do
				local town = townOf(k, cell)
				if town and town.decks then
					local floors, water = { cell }, nil
					local sibling = at[-(cell + 1)]
					while sibling and at[sibling + 1] == cell do
						floors[#floors + 1] = sibling
						sibling = sibling + 1
					end
					for _, node in ipairs(floors) do
						if val[node + 1] == 2 then
							water = math.max(water or z[node + 1], z[node + 1])
						end
					end
					local painted = math.floor((paint[cell] or 0) * 63 + 0.5)
					for _, node in ipairs(floors) do
						if val[node + 1] == 2 then
							nodes[node] = painted > 0 and 0 or nodes[node] and 0
						elseif val[node + 1] == 1 and water and z[node + 1] > water then
							nodes[node] = not town.paved and nodes[node] and nodes[node] > 0 and nodes[node] or 63
						elseif val[node + 1] == 1 and nodes[node] and nodes[node] > 0 then
							nodes[node] = painted > 0 and math.max(painted, nodes[node]) or town.paved and 21 or nodes[node]
						elseif val[node + 1] == 1 and not water and town.piers then
							local x = st.x0 + (math.floor(k / st.ny) * st.C + math.floor(cell / st.C) + 0.5) * st.cs
							local y = st.y0 + ((k % st.ny) * st.C + cell % st.C + 0.5) * st.cs
							nodes[node] = between(x, y, z[node + 1]) and 63 or nodes[node]
						end
					end
				end
			end
			local keys, records = {}, {}'''),
]


# How upstream's tool is run with the engine as patched here, and with what nobody can climb (Navi/Climb.lua, which reads
# Navi_Maps/Climbs): "from" and "to" below are what BakeMap reads and what it reads instead.
BAKE_PATCH = [
    ("	local ns = {}\n", """	local ns = {}
	NaviPathData = { ns = ns }
	ShortestPathForeverPathData = NaviPathData
	for file in assert(io.open("Climbs/Climbs.xml")):read("*a"):gmatch('file="([^"]+)"') do
		dofile("Climbs/" .. file)
	end
"""),
    ("	local trails = assert(", """	local kept = {}
	assert(loadfile("Climb.lua"))("Navi", {
		Terrain = {
			Cache = function()
				return {
					get = function(key)
						return kept[key]
					end,
					put = function(key, value)
						kept[key] = value
					end,
				}
			end,
		},
	})
	local trails = assert("""),
    ("""A ratio q is")
print("-- 1 + q / 63 * 0.5, so 0 is the road itself and 63 is off it; a default edge is 63 and 0 in both modes.")
""", """See PathGrid.lua's ratioOf for a")
print("-- ratio; a default edge is flat ground, here at no preference for roads.")
"""),
    ("""print("-- The same for the walk chosen at the strongest Follow roads preference, 1 + q / 63 * 2. A default edge has no")
print("-- walk worth more than one step over the one above.")
""", """print("-- The same with roads preferred. A default edge is flat ground off the road.")
"""),
]


def replaced(path, pairs):
    text = path.read_text(encoding="utf-8")
    for old, new in pairs:
        if text.count(old) != 1:
            sys.exit(f"{path.name} is not as the patch expects")
        text = text.replace(old, new)
    path.write_text(text, encoding="utf-8")


BASE64 = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"


def bake_edges(source, cells, engine, root):
    """Data/RoadEdges.lua as upstream's own tool bakes it from these road cells, with the engine files given."""
    with tempfile.TemporaryDirectory() as folder:
        archive = git(source, "archive", PIN, "Data", "Routing", "Nav", "tools")
        subprocess.run(["tar", "-x", "-C", folder], input=archive, check=True)
        folder = Path(folder)
        for path, data in engine.items():
            if path.startswith("Routing/"):
                write(folder / path, data)
        write(folder / "Data/RoadCells.lua", cells)
        shutil.copytree(root / MAPS / "Climbs", folder / "Climbs")
        shutil.copy(root / "Navi/Climb.lua", folder)
        replaced(folder / "tools/bake_road_coverage.lua", COVERAGE_PATCH)
        replaced(folder / "tools/bake_roads.lua", BAKE_PATCH)
        # a record of Climbs is longer than any of upstream's own
        replaced(folder / "tools/nav_encoding.lua", [
            ('ffi.new("unsigned char[16384]"), ffi.new("unsigned long[1]", 16384)',
             'ffi.new("unsigned char[1048576]"), ffi.new("unsigned long[1]", 1048576)')])
        # one process a map, side by side
        edges = subprocess.run(["nice", "-n", "19", "luajit", "tools/bake_roads.lua"], cwd=folder, check=True,
                               stdout=subprocess.PIPE).stdout

    # The ratios of a cluster, which are most of the file, packed as the walking maps are; with a run of edges that have
    # none, "=" and its length in two symbols, written out, so that every edge takes four and none is read for another.
    def packed(line):
        symbols, flat, at = line[2], b"", 0
        while at < len(symbols):
            if symbols[at] == ord("="):
                flat += b"====" * (BASE64.index(symbols[at + 1]) * 64 + BASE64.index(symbols[at + 2]))
                at += 3
            else:
                flat += symbols[at:at + 4]
                at += 4
        return line[1] + base64.b64encode(zlib.compress(flat, 9)) + line[3]

    ratios, mark, rest = edges.partition(b"ns.RoadNodeCoverage = {")
    if not mark:
        sys.exit("the bake has no coverage")
    ratios = re.sub(rb'^(\t\t\[\d+\] = ")([^"]*)(",)$', packed, ratios, flags=re.MULTILINE)
    edges = ratios + mark + rest + b"\n-- Each string of RoadEdges and RoadEdgesStrong is base64 of zlib of four symbols an edge.\n"
    return edges + ("\n-- Where the towns are: name, map, south, east, north, west.\nns.Towns = {%s}\n" % TOWNS).encode()


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def toc_block(toc, files):
    lines = ["Engine\\Host.lua"]
    lines += ["Engine\\spf\\" + f.replace("/", "\\") for f in files]
    lines += ["Engine\\Ready.lua"]
    block = "# engine\n" + "".join(line + "\n" for line in lines) + "# /engine\n"
    text, count = re.subn(r"^# engine\n.*?^# /engine\n", lambda _: block, toc, flags=re.MULTILINE | re.DOTALL)
    if count != 1:
        sys.exit("Navi.toc needs one '# engine' ... '# /engine' block")
    return text


def road_cells(read):
    cells = solid_roads(read("Data/RoadCells.lua"), read("Data/ZoneCells.lua"), read("Nav/Nav%d.lua" % UPSTREAM_PAINT[0]))
    paths = (Path(__file__).resolve().parent / "paths.txt").read_text(encoding="ascii").partition("\n")[2]
    return add_paths(cells, paths, {number: read(f"Nav/Nav{number}.lua") for number in (0, 1)})


def run(source, out, bake):
    head = git(source, "rev-parse", "HEAD").decode().strip()
    if head != PIN:
        sys.exit(f"{source} is at {head}, not the pinned {PIN}")

    def read(path):
        return git(source, "show", f"{PIN}:{path}")

    tree = set(git(source, "ls-tree", "-r", "--name-only", PIN).decode().splitlines())
    listed = read("ShortestPathForever.toc").decode().splitlines()
    order = [line.strip().replace("\\", "/") for line in listed if line.strip() and not line.startswith("#")]
    files = [f for f in order if takes(f)]
    missed = sorted(f for f in tree if takes(f) and f not in files)
    if missed:
        sys.exit(f"wanted files absent from the upstream TOC: {missed}")

    cells = road_cells(read)
    missed = sorted(set(PATCHES) - set(files))
    if missed:
        sys.exit(f"patched files that are not imported: {missed}")
    # Everything is made before anything is touched, so a failure leaves the last engine whole.
    engine = {f: convert(cells if f == "Data/RoadCells.lua" else patch(f, read(f))) for f in files}
    made = {out / ENGINE / f: data for f, data in engine.items()}
    nav = sorted(f for f in tree if f.startswith("Nav/"))
    made.update({out / MAPS / f: convert(read(f)) for f in nav})
    if bake:
        made[out / MAPS / "RoadEdges.lua"] = convert(bake_edges(source, cells, engine, out))
    toc = out / "Navi/Navi.toc"
    made[toc] = toc_block(toc.read_text(encoding="utf-8"), files).encode("utf-8")

    for generated in (out / ENGINE, out / MAPS / "Nav"):
        shutil.rmtree(generated, ignore_errors=True)
    for path, data in made.items():
        write(path, data)
    print(f"imported {len(files)} engine files and {len(nav) + bake} map files")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="a checkout of the pinned commit (default: clone it)")
    parser.add_argument("--out", type=Path, default=Path(__file__).resolve().parent.parent,
                        help="repository to write into (default: this one)")
    parser.add_argument("--no-bake", action="store_true", help="do not rebake the road edges")
    args = parser.parse_args()
    if args.source:
        run(args.source.expanduser(), args.out, not args.no_bake)
        return
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run(["git", "clone", "--quiet", "--no-checkout", REPO, folder], check=True)
        git(folder, "checkout", "--quiet", PIN)
        run(Path(folder), args.out, not args.no_bake)


if __name__ == "__main__":
    main()
