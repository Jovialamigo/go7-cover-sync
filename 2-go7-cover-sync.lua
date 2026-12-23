-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Includes EPUB Guard 3.1, derived from KOReader contributors' plugins/kosync.koplugin/main.lua.
-- GO7 Cover Sync 1.3.2 (experimental). KOReader Android / EPUB / CrossPoint.
-- Automatic conflict prompts require companion 1.3. Keep ONYX sleep Wi-Fi and KOReader auto-sync off.
local ok, android = pcall(require, "android")
if not ok or android.app.activity.sdkVersion < 29 then return end
local UI = require("ui/uimanager")
local Device = require("device")
local socket = require("socket")
local dir = require("datastorage"):getPatchesDir() .. "/"
local host = "https://sync.crosspointreader.com"
local testfile = dir .. "go7-cover.test"
local function exists(path)
    local f = io.open(path, "r")
    if not f then return false end
    f:close()
    return true
end
local function log(...)
    local path = dir .. "go7-cover.log"
    local f = io.open(path, "a")
    if not f then return end
    if (f:seek("end") or 0) > 65536 then
        f:close()
        f = io.open(path, "w")
        if not f then return end
    end
    local t = socket.gettime()
    f:write(os.date("%Y-%m-%d %H:%M:%S",math.floor(t)),string.format(".%03d",math.floor(t*1000)%1000))
    for i=1,select("#",...) do f:write(" ",tostring((select(i,...)))) end
    f:write("\n")
    f:close()
end
local function safe(fn)
    return function(...)
        if not pcall(fn,...) then pcall(log,"handler error") end
    end
end

-- Activity pause also fires on task switches. Never push on that alone.
local function sleeping()
    local activity=android.app.activity
    return android.jni:context(activity.vm,function(j)
        local e=j.env
        local success,interactive=pcall(function()
            local power=j:callObjectMethod(activity.clazz,"getSystemService",
                "(Ljava/lang/String;)Ljava/lang/Object;",e[0].NewStringUTF(e,"power"))
            if e[0].ExceptionCheck(e)~=0 or power==nil then return true end
            return j:callBooleanMethod(power,"isInteractive","()Z")
        end)
        if e[0].ExceptionCheck(e)~=0 then
            e[0].ExceptionClear(e)
            return false
        end
        return success and interactive==false
    end)
end
local function connected()
    local up,kind=android.getNetworkInfo()
    return tonumber(up)==1 and tonumber(kind)==1
end
-- ContentResolver.call uses only an operation name. Never pass a book or credentials.
local function wifi(operation)
    local activity = android.app.activity
    return android.jni:context(activity.vm, function(j)
        local e = j.env
        local function str(s) return e[0].NewStringUTF(e,s) end
        local function checked(obj)
            if e[0].ExceptionCheck(e) ~= 0 or obj == nil then error("provider unavailable") end
            return obj
        end
        local success, result = pcall(function()
            local resolver = checked(j:callObjectMethod(activity.clazz,
                "getContentResolver", "()Landroid/content/ContentResolver;"))
            local b = checked(j:callObjectMethod(resolver, "call",
                "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Landroid/os/Bundle;)Landroid/os/Bundle;",
                str("local.go7.sleepwifi"), str(operation), nil, nil))
            return j:callBooleanMethod(b,"getBoolean","(Ljava/lang/String;)Z",str("ok"))
        end)
        if e[0].ExceptionCheck(e) ~= 0 then
            e[0].ExceptionClear(e)
            return nil
        end
        if success then return result == true end
    end)
end

-- Page 1 is also the engine's result for a nonexistent XPointer.
local function locate(doc, xp, scroll)
    if type(xp) ~= "string" or xp == "" or #xp > 4096 then return end
    if not doc:isXPointerInDocument(xp) then return end
    local page = doc:getPageFromXPointer(xp)
    if not page or page < 1 or page > doc:getPageCount() then return end
    if scroll and page > 1 and (doc:getPosFromXPointer(xp) or 0) <= 0 then return end
    return page
end

-- A CrossPoint character offset can count whitespace collapsed by CRE.
-- Retain the fragment, ancestors, heading and text-node index. Never
-- walk up to the chapter or infer a page from percentage alone.
local function resolve(doc, xp, scroll)
    local page = locate(doc, xp, scroll)
    if page then return xp, page, "exact" end
    if type(xp) ~= "string" or #xp > 4096 then return end
    local node = xp:match("^(.*/text%(%)[%[%]%d]*)%.%d+$")
    if not node then return end
    local block = node:match("^(.*)/text%(")
    local tag = block and (block:match("/([%w]+)%[%d+%]$") or block:match("/([%w]+)$"))
    if not tag then return end
    local start = node..".0"
    local first = locate(doc, start, scroll)
    local parent = locate(doc, block, scroll)
    if tag:match("^h[1-6]$") and first and first == parent and first > 1 then
        return start, first, "heading"
    end
    if (tag == "p" or tag == "li" or tag:match("^h[1-6]$")) and parent and parent > 1 then
        return block, parent, "block"
    end
end

-- Keep the original CrossPoint address for conflict checks. A recovered
-- paragraph is a suggested destination, never proof of an exact match.
local function resolveRemote(p, doc, r)
    local scroll = p.view and p.view.view_mode == "scroll"
    local xp, page, kind = resolve(doc, r.xp, scroll)
    local count = doc:getPageCount()
    if not page or (page == 1 and r.pct * count > 1.5) then return false end
    r.raw, r.xp, r.page, r.kind = r.xp, xp, page, kind
    r.confirm = kind == "block" or (page == 1 and p.ui.rolling.current_page ~= 1)
        or (kind == "heading" and math.abs(page/count - r.pct) > 0.05)
    return true
end

-- KOReader can reuse a stale partial_md5_checksum from the sidecar.
-- Check the actual file again at transfer boundaries. Never repair on the fly.
local function verifiedId(p)
    local ok, id, actual = pcall(function()
        if p.settings.checksum_method and p.settings.checksum_method ~= 0 then return end
        return p:getDocumentDigest(), require("util").partialMD5(p.ui.document.file)
    end)
    if ok and type(actual) == "string" and actual ~= "" and actual == id then return id end
    log("EPUB identity blocked", ok and actual and id and "mismatch" or "unavailable")
    return nil, "Не удалось подтвердить ID книги по файлу EPUB. Синхронизация отменена."
end

-- An anchor belongs to the account that opened the reader. A sign-in
-- change requires reopening the book before automatic transfers resume.
local function sameSession(p)
    local s = p.go7_session
    return not s or (p.settings.username == s.username and p.device_id == s.device)
end

local function snapshot(p)
    local d,s=p.ui and p.ui.document,p.settings
    if not d or not p.ui.rolling or not d.file:lower():match("%.epub$") or UI.looper
        or s.auto_sync or not s.username or not s.userkey or not p.device_id or not sameSession(p)
        or (s.custom_server or ""):gsub("/$","")~=host then return end
    local id, reason = verifiedId(p)
    if not id then return nil, reason end
    local xp,page,pct=p:getLastProgress(),d:getCurrentPage(),p:getLastPercent()
    if not page or not pct or not (pct>=0 and pct<=1)
        or page~=p.ui.rolling.current_page or locate(d,xp)~=page then return end
    return {doc=d,id=id,xp=xp,page=page,pct=pct,offset=p.ui.rolling.current_pos}
end
local function same(a,b)
    return a and b and a.doc==b.doc and a.id==b.id and a.xp==b.xp and a.page==b.page
end
local function client(p, explicit, manual)
    local c=require("KOSyncClient"):new{custom_url=host,service_spec=p.path.."/api.json"}
    -- Only this instance uses the longer timeout. Keep KOSync defaults intact.
    if manual and UI.looper then return c end
    local raw=c.client
    -- The normal KOSync endpoint may silently ignore a deliberate rewind.
    -- Only a user-confirmed BOOX choice uses CrossPoint's explicit edit API.
    if explicit then
        local fields={"document","progress","percentage","device","device_id"}
        raw=require("Spore").new_from_lua{
            base_url=host, methods={update_progress={
                path="/api/v1/progress", method="PUT", required_params=fields,
                payload=fields, expected_status={200,401},
            }},
        }
    end
    local net=require("socketutil")
    local adapter={}
    function adapter:reset_middlewares(...) return raw:reset_middlewares(...) end
    function adapter:enable(...) return raw:enable(...) end
    local function request(method,verb,payload)
        local b,t=net.block_timeout,net.total_timeout
        net:set_timeout(manual and 15 or 6, manual and 20 or 9)
        local ok,response=pcall(method,raw,payload)
        net:set_timeout(b,t)
        if not ok then
            local msg=tostring(response):lower()
            local timeout=msg:find("timeout",1,true) or msg:find("wantread",1,true)
            if verb == "GET" and timeout then c.go7_timeout = true end
            log(verb,timeout and "timeout" or "request error")
            error(response,0)
        end
        return response
    end
    function adapter:get_progress(payload) return request(raw.get_progress,"GET",payload) end
    function adapter:update_progress(payload) return request(raw.update_progress,"PUT",payload) end
    c.client=adapter
    return c
end
local function read(p,pos)
    local r
    client(p):get_progress(p.settings.username,p.settings.userkey,pos.id,function(success,b)
        if not success or type(b)~="table" or b.document~=pos.id then return end
        local page,pct=locate(pos.doc,b.progress),tonumber(b.percentage)
        if not page or not pct or not (pct>=0 and pct<=1) then return end
        r={doc=pos.doc,id=b.document,xp=b.progress,page=page,pct=pct,
           stamp=tonumber(b.timestamp),own=b.device_id==p.device_id}
    end)
    if r then log("GET",pos.page,r.page,"exact",same(pos,r),"own",r.own,"ts",r.stamp)
    else log("GET unavailable or invalid") end
    return r
end
local function push(p,pos,explicit)
    local c=client(p,explicit)
    -- Bypass the optional CrossPoint statistics/annotations listener and the KOSync queue.
    local send=c.crosspoint_stats_original or c.update_progress
    local stamp
    log("PUT",pos.page)
    send(c,p.settings.username,p.settings.userkey,pos.id,nil,pos.xp,pos.pct,
        p.settings.kosync_hostname or Device.model,p.device_id,function(success,status,body)
            if success and status==200 and type(body)=="table" and body.document==pos.id then
                stamp=tonumber(body.timestamp)
            end
            log("HTTP",status,"ack",stamp)
        end)
    return stamp
end

local function notice(text)
    UI:show(require("ui/widget/infomessage"):new{ text=text, timeout=1.6 })
end

-- Actions belong to the reader. No global interception of Android network settings.
local function addActions(p, busy)
    local dispatcher = require("dispatcher")
    local function action(id, event, op, title)
        dispatcher:registerAction("go7_wifi_"..id, {
            category="none", event=event, title=title, device=true,
        })
        p["on"..event] = function()
            if busy() then return notice("Идёт синхронизация.") end
            local ok = wifi(op)
            log("gesture", op, ok)
            if not ok then
                notice("Wi-Fi недоступен. Проверьте GO7 Cover Sync.")
                return
            end
            UI:scheduleIn(0.7, function()
                if not sleeping() and not busy() then
                    notice(wifi("ready") and "Wi-Fi включён" or "Wi-Fi выключен")
                end
            end)
        end
    end
    action("on", "GoSevenWifiOn", "enable", "Wifi включить (plugin)")
    action("off", "GoSevenWifiOff", "disable", "Wifi выключить (plugin)")
    action("toggle", "GoSevenWifiToggle", "toggle", "Wifi переключить (plugin)")
end

-- Timestamp the GET in the worker, before IPC and menu rendering. Use
-- elapsed time on this device, independent of the server and wall clocks.
local hasTime, Time = pcall(require, "ui/time")
local function comparisonTime()
    if hasTime and Time.boottime_or_monotonic then
        local ok, tick = pcall(Time.boottime_or_monotonic)
        if ok and type(tick) == "number" then return tick end
    end
end

local function freshChoice(remote)
    if not remote.received then return false end
    local now = comparisonTime()
    return now and now >= remote.received and now - remote.received < Time.s(30)
end

-- Keep network I/O off KOReader's UI thread. The child never touches JNI, CRE
-- or UI. A bounded one-way pipe carries only a candidate, never credentials.
local function worker(p, id, upload, comparison)
    local util = require("ffi/util")
    local json = require("json")
    local function fetch()
        if upload then
            local ack = push(p, upload, comparison)
            return ack and json.encode{ack=ack} or ""
        end
        local result = ""
        local reader = client(p)
        reader:get_progress(p.settings.username, p.settings.userkey, id, function(ok, b)
            if not ok or type(b) ~= "table" then return end
            if comparison and not next(b) then
                result = json.encode{empty=true}
                return
            end
            if b.document ~= id then return end
            if type(b.progress) ~= "string" or #b.progress > 4096 then return end
            local pct, stamp = tonumber(b.percentage), tonumber(b.timestamp)
            if not pct or not (pct >= 0 and pct <= 1) or not stamp or stamp <= 0 then return end
            local device = comparison and type(b.device) == "string" and #b.device <= 128 and b.device or nil
            result = json.encode{xp=b.progress, pct=pct, stamp=stamp, own=b.device_id == p.device_id,
                received=comparison and comparisonTime() or nil,
                device=device, source=comparison and type(b.device_id) == "string"
                    and #b.device_id <= 256 and b.device_id or nil}
        end)
        if reader.go7_timeout then return "retry" end
        return result
    end
    local pid, fd = util.runInSubProcess(function(_, out)
        local ok, data = pcall(fetch)
        util.writeToFD(out, ok and #data < 4096 and data or "", true)
    end, true)
    if not pid then return end
    local function collect()
        if not fd or not util.isSubProcessDone(pid) then return end
        local f = fd
        fd = nil
        local data = util.readAllFromFD(f)
        return true, data
    end
    local function dispose()
        if not fd or collect() then return end
        util.terminateSubProcess(pid)
        local function reap()
            if fd and not collect() then UI:scheduleIn(0.2, reap) end
        end
        UI:scheduleIn(0.1, reap)
    end
    local function result()
        local done, data = collect()
        if not done then return false end
        if data == "retry" then return true, nil, true end
        if data and #data > 0 then return true, json.decode(data) end
        return true
    end
    return result, dispose
end

-- Poll the subprocess every 100 ms. While it is still running, check
-- Android settings only once per second. Always recheck on completion
-- and before dispatching another request. Suspend/close cancel directly.
local function pollWorker(t)
    if not t.result then return end
    local done, response, timeout = t.result()
    if done then return "done", response, timeout end
    t.ticks = t.ticks + 1
    if t.ticks > 120 then return "timeout" end
    return t.ticks % 10 == 0 and "check" or "waiting"
end

-- Closing a Reader destroys its document. Keep only plain data in the
-- outbox and use a single UI-scheduled worker across reader instances.
local Queue = {}
local storage = require("datastorage")
local queuePath = storage.getSettingsDir and storage:getSettingsDir().."/go7-close-queue.json"
local draining
local function account(p)
    local s = p.settings
    if not queuePath or not s or s.auto_sync or not s.username or not s.userkey or not p.device_id or not sameSession(p)
        or (s.custom_server or ""):gsub("/$", "") ~= host
        or (s.checksum_method and s.checksum_method ~= 0) then return end
    return require("ffi/sha2").md5(s.username.."\0"..p.device_id)
end

-- Old builds stored a single timestamp per book. Retain that floor for
-- existing readers, but never mix new confirmations across accounts.
local function watermark(p, id, stamp)
    if not G_reader_settings then return 0 end
    local name = "go7_progress_stamps"
    local saved = G_reader_settings:readSetting(name, {})
    if type(saved) ~= "table" then saved = {} end
    local owner = account(p)
    local key = owner and owner..":"..id or id
    local old = tonumber(saved[key]) or tonumber(saved[id]) or 0
    if stamp and stamp > old and (owner or not queuePath) then
        saved[key] = stamp
        G_reader_settings:saveSetting(name, saved)
    end
    return old
end

-- Remember the last confirmed address and one explicit dismissal per
-- account/book. Only fingerprints go into KOReader settings.
local fallbackState = {}
local function comparisonState(p, id, update)
    local owner = account(p)
    if not owner then return {} end
    local name, key = "go7_comparison_state", owner..":"..id
    local data = G_reader_settings and G_reader_settings:readSetting(name, {}) or fallbackState
    if type(data) ~= "table" then data = {} end
    local state = type(data[key]) == "table" and data[key] or {}
    if update then
        data[key] = update
        if G_reader_settings then G_reader_settings:saveSetting(name, data) else fallbackState = data end
    end
    return state
end

local function fingerprint(xp)
    return require("ffi/sha2").md5("go7:"..xp)
end

-- CRE can replace the start of a heading with the empty page anchor
-- immediately before it. Only accept that pair, verified in the live DOM.
-- Never use this for server write authorization, ACKs or pending rows.
local function headingAt(d, xp)
    local page = locate(d, xp)
    if not page or page <= 1 then return end
    local pageStart = d:getPageXPointer(page)
    local start = pageStart and d:getNormalizedXPointer(pageStart)
    if not start then return end
    local parent = start:match("^(.*)/a$") or start:match("^(.*)/a%[1%]$")
    if not parent or d:getTextFromXPointer(start) ~= "" then return end
    local first = d:getNextVisibleChar(start)
    if not first or first:sub(1, #parent + 1) ~= parent.."/" then return end
    local path = first:sub(#parent + 2):gsub("%[1%]", "")
    if not (path:match("^h[1-6]/text%(%)%.0$") or path:match("^h[1-6]/a/text%(%)%.0$")) then return end
    local normalized = d:getNormalizedXPointer(xp)
    if normalized ~= first and normalized ~= start then return end
    if locate(d, start) ~= page or locate(d, first) ~= page
        or d:compareXPointers(start, first) ~= 1 then return end
    local y = d:getPosFromXPointer(start)
    if not y or y <= 0 or y ~= d:getPosFromXPointer(first) then return end
    return fingerprint("heading:"..page..":"..start.."\0"..first)
end

local function heading(p, id, xp)
    if not xp or not (xp:match("/a$") or xp:match("/a%[1%]$") or xp:match("%.0$")) then return end
    local anchor = p.go7_anchor
    if not anchor or anchor.id ~= id or p.go7_closed or not p.ui or anchor.doc ~= p.ui.document then return end
    local view = p.view or p.ui.view
    if view and view.view_mode == "scroll" then return end
    -- Older CRE builds and incomplete layouts fall back to strict comparison.
    local ok, key = pcall(headingAt, anchor.doc, xp)
    if ok then return key end
end

local function sameHeading(p, pos, other)
    if not other or other.id ~= pos.id or other.doc ~= pos.doc or other.page ~= pos.page then return false end
    local key = heading(p, pos.id, pos.xp)
    return key ~= nil and key == heading(p, pos.id, other.xp)
end

-- CRE may omit redundant [1] indexes. Require a valid text address,
-- the same offset and page, and engine confirmation of character equality.
-- These keys are only for auto-pull, never for a queue ACK or a PUT.
local function textKey(p, id, xp)
    local a = p.go7_anchor
    if not a or a.id ~= id or p.go7_closed or not p.ui or a.doc ~= p.ui.document
        or not (xp:match("/text%(%)%.%d+$") or xp:match("/text%(%)%[%d+%]%.%d+$")) then return end
    local ok, key = pcall(function()
        local d = a.doc
        local normalized = d:getNormalizedXPointer(xp)
        if not normalized or normalized:gsub("%[1%]", "") ~= xp:gsub("%[1%]", "") then return end
        local page = locate(d, xp)
        if page and locate(d, normalized) == page and d:compareXPointers(xp, normalized) == 0 then
            return fingerprint(normalized)
        end
    end)
    if ok then return key end
end

local function sameOpeningPoint(p, pos, other)
    if not other or other.id ~= pos.id or other.doc ~= pos.doc or other.page ~= pos.page then return false end
    if sameHeading(p, pos, other) then return true end
    local key = textKey(p, pos.id, pos.xp)
    return key ~= nil and key == textKey(p, pos.id, other.xp)
end

local function baseState(p, id, xp)
    return {base=fingerprint(xp), heading=heading(p, id, xp), text=textKey(p, id, xp)}
end

local function confirmed(p, id, xp, stamp)
    watermark(p, id, stamp)
    local a = p.go7_anchor
    if a and a.id == id then p.go7_confirmed = xp end
    if queuePath then comparisonState(p, id, baseState(p, id, xp)) end
end

-- A local starting point protects offline reading across reopen. It is
-- not a server confirmation and grants no permission to send anything.
local function rememberStart(p, pos, anchor, state)
    if state.base or pos.xp == anchor.xp or sameOpeningPoint(p, pos, anchor) then return end
    local start = baseState(p, pos.id, anchor.xp)
    state.base, state.heading, state.text = start.base, start.heading, start.text
    comparisonState(p, pos.id, state)
end

local function loadQueue()
    local f, _, errno = io.open(queuePath, "rb")
    if not f then
        if errno == 2 then return {version=1, entries={}} end
        return nil
    end
    local bytes = f:read("*a")
    f:close()
    local ok, q = pcall(require("json").decode, bytes)
    if ok and type(q) == "table" and q.version == 1 and type(q.entries) == "table" then return q end
    -- Do not overwrite an unreadable or newer format.
    log("queue unreadable")
end

local function saveQueue(q)
    local tmp = queuePath..".tmp"
    local data = require("json").encode(q)
    local f = io.open(tmp, "wb")
    if not f then return false end
    local ok = f:write(data) and f:flush()
    if ok then ok = require("ffi/util").fsyncOpenedFile(f) end
    local closed = f:close()
    if not ok or not closed or not os.rename(tmp, queuePath) then return false end
    local util = require("ffi/util")
    if util.fsyncDirectory then util.fsyncDirectory(queuePath) end
    return true
end

local function validRow(key, row, owner)
    return type(row) == "table" and type(row.id) == "string" and key == owner..":"..row.id
        and type(row.file) == "string" and row.file:lower():match("%.epub$")
        and type(row.xp) == "string" and #row.xp > 0 and #row.xp <= 4096
        and type(row.base) == "string" and #row.base > 0 and #row.base <= 4096
        and (row.attempt == nil or (type(row.attempt) == "string"
            and #row.attempt > 0 and #row.attempt <= 4096 and row.attempt ~= row.base))
        and row.base ~= row.xp and type(row.pct) == "number" and row.pct >= 0 and row.pct <= 1
        and type(row.at) == "number"
end

local function entry(p, id)
    local owner = account(p)
    if not owner then return end
    local q = loadQueue()
    if not q then return end
    local key = owner..":"..id
    local row = q.entries[key]
    if row ~= nil and not validRow(key, row, owner) then return nil end
    return row, q, key
end

-- A verified manual choice supersedes any queued position for this book.
function Queue.clear(p, id)
    local old, q, key = entry(p, id)
    if not old then return end
    q.entries[key] = nil
    if not saveQueue(q) then log("queue clear failed") end
end

function Queue.restore(p, pos)
    local old = entry(p, pos.id)
    if not old then return end
    if old.conflict then log("queue needs comparison", pos.page) end
    local page = locate(pos.doc, old.base)
    if page then
        p.go7_anchor = {doc=pos.doc,id=pos.id,xp=old.base,page=page}
        log("queue restored", page, pos.page)
    else
        log("queue invalid base")
    end
end

function Queue.capture(p)
    if not queuePath then return end
    local pos = snapshot(p)
    local base = p.go7_anchor
    if not pos or not base or base.id ~= pos.id or base.doc ~= pos.doc then return end
    if not wifi("close_push") then
        return rememberStart(p, pos, base, comparisonState(p, pos.id))
    end
    local old, q, key = entry(p, pos.id)
    if not q then return log("queue load failed") end
    local start = base.xp
    if not locate(pos.doc, start) then return log("queue invalid base") end
    if start ~= pos.xp and sameHeading(p, pos, base) then return log("queue unchanged heading") end
    if start == pos.xp or pos.doc:compareXPointers(start, pos.xp) ~= 1 then
        -- A rewind must never leave a later, abandoned position ready to send.
        if old then Queue.clear(p, pos.id) end
        return log("queue unchanged or backward")
    end
    -- A confirmed pull may be followed by a turn and close before the
    -- delayed rollback check runs. Its new base supersedes the old conflict.
    local continuing = old and old.base == start and old.file == pos.doc.file
        and p.go7_accepted ~= base
    if continuing and old.xp == pos.xp then return end
    local attempt = continuing and old.attempt or nil
    if attempt and (not locate(pos.doc, attempt)
        or pos.doc:compareXPointers(start, attempt) ~= 1
        or pos.doc:compareXPointers(attempt, pos.xp) ~= 1) then
        attempt = nil
    end
    q.entries[key] = {id=pos.id,file=pos.doc.file,base=start,xp=pos.xp,
        pct=pos.pct,page=pos.page,at=os.time(),attempt=attempt,
        conflict=old and old.conflict and p.go7_accepted ~= base or nil}
    if not saveQueue(q) then return log("queue save failed") end
    log("queue saved", pos.page)
end

function Queue.stop(reason)
    local task = draining
    if not task then return end
    draining = nil
    if task.dispose then pcall(task.dispose) end
    if task.borrowed then pcall(wifi,"finish") end
    log("queue end", reason)
end

-- The file may have been reopened with sending disabled since the snapshot.
-- Never execute sidecar contents or mutate them during a retry.
local function stillSaved(row)
    local file = require("docsettings"):findSidecarFile(row.file, true)
    if not file then return false end
    local f = io.open(file, "r")
    if not f then return false end
    local xp
    for line in f:lines() do
        xp = line:match('^%s*%["last_xpointer"%]%s*=%s*"([^"]+)"')
        if xp then break end
    end
    f:close()
    return xp == row.xp
end

-- A second close may replace a row within the same second.
local function sameRow(current, row)
    return current and not current.conflict and current.xp == row.xp
        and current.base == row.base and current.at == row.at and current.file == row.file
        and current.attempt == row.attempt and current.pct == row.pct and current.page == row.page
end

function Queue.start(p, skipId, ticket)
    if draining or not queuePath or not wifi("close_push") or sleeping() then return end
    local owner = account(p)
    if not owner then return end
    local q = loadQueue()
    if not q then return end
    local rows = {}
    local active = not p.go7_closed and p.go7_anchor
    for key, row in pairs(q.entries) do
        -- A different live position cannot be sent from this row. Avoid
        -- borrowing Wi-Fi for it, but keep the row until a verified update.
        if validRow(key, row, owner) and not row.conflict and row.id ~= skipId
            and (not active or active.id ~= row.id or p:getLastProgress() == row.xp) then
            rows[#rows+1] = row
        end
    end
    if #rows == 0 then return end
    table.sort(rows, function(a,b) return a.at < b.at end)
    local t = {index=1, waits=0, demand=wifi("demand")}
    draining = t
    log("queue begin", #rows)

    local function advance(reason)
        log("queue", reason, rows[t.index].page)
        t.index = t.index + 1
        t.phase, t.preflight = nil, nil
        if not rows[t.index] then return Queue.stop("complete") end
        return 0.05
    end
    local function step()
        local state, r = pollWorker(t)
        if state == "timeout" then return Queue.stop("timeout") end
        if state == "waiting" then return 0.1 end
        if sleeping() or not wifi("close_push") or account(p) ~= owner
            or (t.demand and not wifi("demand")) then return Queue.stop("paused") end
        if state == "check" then return 0.1 end
        if not t.online then
            t.waits = t.waits + 1
            if t.waits > 60 then return Queue.stop("offline") end
            if wifi("changing") then return 0.25 end
            if t.demand and not t.borrowed then
                if not wifi("borrow") then return Queue.stop("denied") end
                t.borrowed = true
            elseif not t.demand and not wifi("ready") then return Queue.stop("offline") end
            if not connected() or not wifi("ready") then return 0.25 end
            t.online = true
        elseif not t.result and (not connected() or not wifi("ready")) then
            return Queue.stop("offline")
        end
        local row = rows[t.index]
        if not t.result then
            local current, disk, key = entry(p,row.id)
            if not sameRow(current, row) then return advance("changed") end
            local live
            if not p.go7_closed and p.go7_anchor and p.go7_anchor.id == row.id then
                live = snapshot(p)
                if not live or live.id ~= row.id or (t.phase ~= "verify" and live.xp ~= row.xp) then
                    return advance("reader moved")
                end
            end
            -- snapshot already checked the live EPUB. A queued copy at
            -- another path still needs its own independent identity check.
            if (not live or live.doc.file ~= row.file) and require("util").partialMD5(row.file) ~= row.id then
                return advance("identity blocked")
            end
            if not live and t.phase == "write" and not stillSaved(row) then
                return advance("saved position changed")
            end
            -- Remember a possible commit even if KOReader dies before the
            -- ACK. The marker alone never authorizes a later write.
            if t.phase == "write" and current.attempt ~= row.xp then
                current.attempt = row.xp
                if not saveQueue(disk) then return Queue.stop("save failed") end
                row.attempt = current.attempt
            end
            t.result, t.dispose = worker(p, row.id, t.phase == "write" and row or nil)
            if not t.result then return Queue.stop("worker unavailable") end
            t.ticks = 0
            return 0.1
        end
        t.result, t.dispose = nil, nil
        if t.phase == "write" then
            -- A lost ACK can still mean success. Only a fresh GET can clear a row.
            t.phase = "verify"
            return 0.1
        end
        if not r then return advance("unavailable") end
        if r.stamp < math.max(watermark(p, row.id), t.preflight or 0) then return advance("stale") end
        local current, disk, key = entry(p, row.id)
        if not sameRow(current, row) then return advance("changed") end
        if r.xp == row.xp then
            disk.entries[key] = nil
            if not saveQueue(disk) then return Queue.stop("save failed") end
            confirmed(p, row.id, row.xp, r.stamp)
            local a = p.go7_anchor
            if not p.go7_closed and a and a.id == row.id then
                p.go7_anchor = {doc=a.doc,id=row.id,xp=row.xp,page=locate(a.doc,row.xp)}
            end
            return advance(t.phase and "verified" or "already synced")
        end
        -- Only a fresh read from this device at the exact interrupted
        -- target can confirm an intermediate step toward the new target.
        if not t.phase and r.own and row.attempt == r.xp and r.xp ~= row.base
            and r.pct <= row.pct then
            current.base, current.attempt = r.xp, nil
            if not saveQueue(disk) then return Queue.stop("save failed") end
            row.base, row.attempt = r.xp, nil
            local a = p.go7_anchor
            if not p.go7_closed and a and a.id == row.id then
                p.go7_anchor = {doc=a.doc,id=row.id,xp=row.base,page=locate(a.doc,row.base)}
            end
            log("queue intermediate verified", row.page)
        end
        if r.xp ~= row.base then
            current.conflict = true
            if not saveQueue(disk) then return Queue.stop("save failed") end
            return advance("conflict")
        end
        if t.phase == "verify" then return advance("unconfirmed") end
        t.phase, t.preflight = "write", r.stamp
        return 0.01
    end
    local function poll()
        if draining ~= t then return end
        local ok, delay = pcall(step)
        if not ok then return Queue.stop("error") end
        if type(delay) == "number" then UI:scheduleIn(delay, poll) end
    end
    UI:scheduleIn(0.35, poll)
    -- Take ownership only once a worker has actually been scheduled.
    -- The queue still checks the live position and performs its own GET.
    if ticket and ticket.demand and ticket.acquired and t.demand and wifi("ready") then
        t.borrowed, ticket.acquired = true, false
    end
end

local function guardLog(line, reset)
    pcall(function()
        local f = io.open(dir.."kosync-position.txt", reset and "w" or "a")
        if f then
            if not reset and (f:seek("end") or 0) > 65536 then
                f:close()
                f = assert(io.open(dir.."kosync-position.txt", "w"))
            end
            f:write(os.date("%Y-%m-%d %H:%M:%S "), line, "\n")
            f:close()
        end
    end)
end

local function message(text)
    UI:show(require("ui/widget/infomessage"):new{ text = text, timeout = 4 })
end

-- A page notification produced by a sync or rollback is not a local turn.
local function navigate(p, xp, page)
    p.go7_applying = true
    local ok = pcall(function()
        if xp then p:syncToProgress(xp)
        else p.ui:handleEvent(require("ui/event"):new("GotoPage", page)) end
    end)
    p.go7_applying = nil
    p.go7_local_move = nil
    p.go7_page = p.ui.rolling.current_page
    return ok
end

-- Every download goes through the same engine checks. Manual KOSync
-- also supports scroll and two-page layouts and may finish asynchronously.
local function moveGuarded(p, doc, r, active, quiet, strict)
    local rolling = p.ui.rolling
    local before, saved = rolling.current_page, rolling.xpointer
    local scroll = p.view and p.view.view_mode == "scroll"
    local count = doc:getPageCount()
    local previous, accepted = p.go7_anchor, p.go7_accepted
    local function valid()
        return active() and doc:getPageCount() == count
    end
    local function rollback(text)
        if not valid() then return end
        if locate(doc, saved, scroll) == before then navigate(p, saved)
        elseif before then navigate(p, nil, before) end
        p.go7_anchor, p.go7_accepted = previous, accepted
        guardLog("rollback="..tostring(rolling.current_page))
        if not quiet then message(text) end
    end
    if not valid() or locate(doc, r.xp, scroll) ~= r.page then return false end
    local ok = navigate(p, r.xp)
    if not valid() then return false end
    local spread = not scroll and doc.getVisiblePageCount and doc:getVisiblePageCount() > 1
    local function matches(n)
        return n == r.page or (spread and n == r.page - 1 and n > 1)
    end
    guardLog("immediate="..tostring(rolling.current_page).." engine="..tostring(doc:getCurrentPage()))
    local now = strict and snapshot(p)
    if not ok or not matches(rolling.current_page) or not matches(doc:getCurrentPage())
        or (strict and not same(now, r)) then
        rollback("Переход не подтверждён. Проверьте текущую страницу.")
        return false
    end
    if r.kind == "exact" and p.go7_anchor and p.go7_anchor.xp == r.xp then
        p.go7_accepted = p.go7_anchor
    end
    UI:scheduleIn(1.5, function()
        if not valid() or rolling.xpointer ~= r.xp then return end
        guardLog("after="..tostring(rolling.current_page).." engine="..tostring(doc:getCurrentPage()))
        if r.page > 1 and (rolling.current_page == 1 or doc:getCurrentPage() == 1) then
            if before and before > 1 then rollback("Не удалось удержать позицию в книге.") end
            return
        end
        if r.id then
            safe(Queue.clear)(p, r.id)
            if r.stamp and r.kind == "exact" then confirmed(p, r.id, r.xp, r.stamp) end
        end
    end)
    return true
end

local function installGuard(plugin)
    local original = plugin.getProgress
    if plugin._epub_pull_guard or not original or not plugin.syncToProgress then return end
    plugin._epub_pull_guard = true
    guardLog("GO7 1.3.2 attached")
    function plugin:getProgress(ensure, interactive)
        local doc = self.ui and self.ui.document
        if not interactive or not doc or not doc.file or not doc.file:lower():match("%.epub$")
            or (doc.info and doc.info.has_pages) or not self.settings.username or not self.settings.userkey
            or (self.settings.custom_server or ""):gsub("/$", "") ~= "https://sync.crosspointreader.com" then
            return original(self, ensure, interactive)
        end
        if not self.ui.rolling or not doc.isXPointerInDocument or not doc.getCurrentPage then
            return message("Не удалось проверить позицию EPUB.")
        end
        local id = {}
        self.go7_pull = id
        local xp, page = self.ui.rolling.xpointer, self.ui.rolling.current_page
        local function active() return self.go7_pull == id and not self.go7_closed and self.ui.document == doc end
        local function unchanged()
            return active() and self.ui.rolling.xpointer == xp and self.ui.rolling.current_page == page
        end
        guardLog("GO7 1.3.2 manual pull", true)
        if ensure and require("ui/network/manager"):willRerunWhenOnline(function()
            if unchanged() then self:getProgress(true, true) end
        end) then return end
        local function receive(ok, body)
            if not unchanged() then return guardLog("ignored stale response") end
            if not ok or type(body) ~= "table" then
                guardLog("request failed")
                return message("Не удалось загрузить прогресс. Позиция сохранена.")
            end
            local pct = tonumber(body.percentage)
            if not pct or not (pct >= 0 and pct <= 1) then
                guardLog("missing percentage")
                return message("Нет прогресса для этой книги.")
            end
            if body.device == Device.model and body.device_id == self.device_id then
                guardLog("latest=this device")
                return message("Последняя позиция с этого устройства.")
            end
            local digest = self:getDocumentDigest()
            if body.document and body.document ~= digest then return message("Книга на сервере не совпадает.") end
            local r = {xp=body.progress, pct=pct, stamp=tonumber(body.timestamp), id=digest}
            local function apply()
                local valid = resolveRemote(self, doc, r)
                guardLog(string.format("before=%s pages=%d server_pct=%.5f target=%s kind=%s",
                    tostring(page), doc:getPageCount(), pct*100, tostring(r.page), r.kind or "invalid"))
                if not valid then
                    return message("Адрес в EPUB не найден или противоречит прогрессу. Позиция сохранена.")
                end
                if r.page == page and r.xp == xp and doc:getCurrentPage() == page then
                    return guardLog("already on target")
                end
                local count = doc:getPageCount()
                local function move()
                    if unchanged() and doc:getPageCount() == count then
                        moveGuarded(self, doc, r, active, false, false)
                    end
                end
                if r.confirm then
                    guardLog("confirmation required")
                    return UI:show(require("ui/widget/confirmbox"):new{
                        text = r.page == 1 and "Устройство передало начало книги. Открыть страницу 1?"
                            or ("Точное смещение недоступно. Открыть начало блока на стр. "..r.page.."?"),
                        cancel_text = "Остаться", ok_text = "Открыть", ok_callback = move,
                    })
                end
                move()
            end
            if not pcall(apply) then
                guardLog("position processing error")
                message("Не удалось обработать позицию EPUB.")
            end
        end
        self.pull_timestamp = UI:getElapsedTimeSinceBoot()
        local function request()
            client(self, false, true):get_progress(self.settings.username, self.settings.userkey,
                self:getDocumentDigest(), receive)
        end
        if not pcall(request) then receive(false) end
    end
end

local function applyPosition(p, pos, r)
    local id = {}
    p.go7_pull = id
    local function active()
        return p.go7_pull == id and p.ui.document == pos.doc and not p.go7_closed
    end
    return moveGuarded(p, pos.doc, r, active, true, true)
end

local function applyAuto(p, pos, r, showChoice, prompts)
    if not r or r.empty then return "unavailable" end
    local d = pos.doc
    if not resolveRemote(p, d, r) then return "invalid" end
    if not same(pos, snapshot(p)) or p.ui.rolling.xpointer ~= pos.xp
        or sleeping() or not wifi("auto_pull") then return "cancel" end
    -- Re-read the outbox after the request. A deferred pull must never
    -- silently replace a pending change, even if the switch just changed.
    local pending, disk = entry(p, pos.id)
    if queuePath and not disk then return "unreadable queue" end
    local latest = watermark(p, pos.id)
    if r.stamp < latest then return "stale" end
    r.doc, r.id = d, pos.id
    if r.kind == "exact" and same(pos, r) then
        p.go7_anchor = pos
        safe(Queue.clear)(p, pos.id)
        confirmed(p, pos.id, pos.xp, r.stamp)
        return "equal"
    end
    local state = comparisonState(p, pos.id)
    local function conflict()
        if not prompts or not wifi("show_conflicts") then return "conflict" end
        local token = fingerprint(table.concat({pos.xp, r.raw, tostring(r.stamp),
            tostring(r.own), r.device or "", r.source or "", tostring(r.pct)}, "\0"))
        if state.dismissed == token then return "dismissed" end
        return showChoice(r, function()
            state.dismissed = token
            comparisonState(p, pos.id, state)
        end)
    end
    if pending then
        -- An exact match to the original base or a prior, recoverable
        -- upload belongs to the queue. Do not write from the dialog path.
        if not pending.conflict then
            if r.raw == pending.base or (r.own and r.raw == pending.attempt
                and r.pct <= pending.pct) then return "queued" end
            if r.raw == pending.xp then return "queued" end
            pending.conflict = true
            if not saveQueue(disk) then return "save failed" end
        end
        return conflict()
    end
    if r.own then return "own" end
    local anchor = p.go7_anchor
    local moved = anchor and anchor.xp ~= pos.xp
    local base = state.base
    local changed = base and base ~= fingerprint(pos.xp)
    if moved and (anchor.xp == r.raw or (r.kind == "exact" and sameOpeningPoint(p, anchor, r))) then
        rememberStart(p, pos, anchor, state)
        return "local only"
    end
    if changed and (base == fingerprint(r.raw) or (r.kind == "exact" and state.text
        and state.text == textKey(p, pos.id, r.raw))) then return "local only" end
    -- A saved base and the current reading session are independent guards.
    -- An equivalent address may only clear the guard it actually proves.
    if r.kind == "exact" then
        local alias = moved and sameOpeningPoint(p, pos, anchor)
        if alias then moved = false end
        if changed and ((alias and base == fingerprint(anchor.xp))
            or (state.text and state.text == textKey(p, pos.id, pos.xp))
            or (state.heading and state.heading == heading(p, pos.id, pos.xp))) then
            changed = false
        end
        if not moved and not changed and sameOpeningPoint(p, pos, r) then return "same point" end
    end
    -- A book reopened without a pending row gets a fresh in-memory anchor.
    -- Keep the original address across restarts until either side is confirmed.
    if moved and not base then rememberStart(p, pos, anchor, state) end
    if moved or changed then return conflict() end
    if r.stamp <= latest or r.stamp <= (p.go7_last_move or 0) then return "stale" end
    if r.kind == "exact" and (r.page < pos.page or d:compareXPointers(pos.xp, r.xp) ~= 1) then
        return conflict()
    end
    if r.confirm then return "confirmation required" end
    if r.page < pos.page or d:compareXPointers(pos.xp, r.xp) ~= 1 then return "behind" end
    if not applyPosition(p, pos, r) then return "rollback" end
    log("auto applied", pos.page, r.page)
    return "advanced"
end

-- TOC and server labels are display-only. Keep each label on a single line.
local function cleanLabel(value)
    if type(value) ~= "string" then return end
    return value:gsub("[%c%s]+", " "):match("^%s*(%S.-)%s*$")
end

local function chapter(toc, pos)
    if not toc or not toc.getTocTitleByPage then return end
    -- A page may contain several headings. Prefer the actual text position.
    local ok, title = pcall(toc.getTocTitleByPage, toc, pos.xp)
    if ok and cleanLabel(title) then return cleanLabel(title) end
    ok, title = pcall(toc.getTocTitleByPage, toc, pos.page)
    if ok then return cleanLabel(title) end
end

local function updatedAt(stamp)
    local day = os.date("%Y-%m-%d", stamp) == os.date("%Y-%m-%d")
        and "Сегодня" or os.date("%d.%m.%Y", stamp)
    return day .. ", " .. os.date("%H:%M", stamp)
end

-- Only the explicit choice path may replace newer progress in either direction.
local function comparisonDialog(p, pos, remote, choose, dismiss, conflict)
    local Font = require("ui/font")
    local Size = require("ui/size")
    local Text = require("ui/widget/textwidget")
    local Group = require("ui/widget/verticalgroup")
    local Span = require("ui/widget/verticalspan")
    local HSpan = require("ui/widget/horizontalspan")
    local Row = require("ui/widget/horizontalgroup")
    local Frame = require("ui/widget/container/framecontainer")
    local Input = require("ui/widget/container/inputcontainer")
    local Gesture = require("ui/gesturerange")
    local equal = remote.kind == "exact" and same(pos, remote)
    local pending = entry(p, pos.id)
    local title = conflict and "Конфликт прогресса" or equal and "Позиции совпадают" or remote.empty and "Нет прогресса на сервере"
        or pending and pending.conflict and "Позиции расходятся"
        or pending and "Прогресс в очереди" or "Сравнить прогресс"
    local dialog = require("ui/widget/buttondialog"):new{
        title=title, title_align="left", use_info_style=false, title_face=Font:getFace("tfont"),
        title_padding=Size.padding.large, width_factor=0.93, tap_close_callback=dismiss,
        buttons={{{text=equal and "Закрыть" or "Отмена", callback=function() choose(nil) end}}},
    }
    local width = dialog:getAddedWidgetAvailableWidth()
    local body = Group:new{align="left", not_focusable=true}
    local function label(text, size, bold, limit)
        return Text:new{text=text, face=Font:getFace("cfont", size), bold=bold or false, max_width=limit}
    end
    local order, newer
    -- A queue timestamp records closing the book. Only a page change
    -- observed at this exact local address can establish relative recency.
    local change = p.go7_local_move
    local localTime = change and change.xp == pos.xp and change.at or nil
    if not remote.empty and not equal then
        order = pos.doc:compareXPointers(pos.xp, remote.xp)
        if localTime and remote.stamp <= os.time() and localTime <= os.time()
            and math.floor(remote.stamp / 60) ~= math.floor(localTime / 60) then
            newer = remote.stamp > localTime and "server" or "local"
        end
    end
    if not equal then
        body[#body+1] = label(remote.empty and "Нажмите на позицию для первой отправки"
            or "Выберите актуальную позицию", 19, false, width)
        if remote.kind == "exact" and remote.page == pos.page then
            local key = order == 0 and textKey(p, pos.id, pos.xp)
            local alias = key and key == textKey(p, pos.id, remote.xp)
            body[#body+1] = label(alias and "Один символ, разные адреса EPUB"
                or "На этой странице выбраны разные места", 18, false, width)
        end
    end
    -- Both page numbers refer to the current BOOX layout. Keep the
    -- original percentages intact for validation and synchronization.
    local pages = pos.doc:getPageCount()
    local function section(side, r, ahead, source)
        local server = side == "server"
        local padding, border = Size.padding.large, Size.border.default
        local inner = width - 2 * (padding + border)
        local content = Group:new{align="left", HSpan:new{width=inner}}
        local function line(text, size, bold)
            content[#content+1] = label(text, size, bold, inner)
        end
        local name = server and "Удалённый прогресс" or "Локальный прогресс"
        if equal then
            line(name, 21, true)
        else
            local action = label(server and "↓  На BOOX" or "↑  На CrossPoint", 18, false, math.floor(inner*0.4))
            local space = inner - action:getSize().w
            local heading = label(name, 22, true, space - Size.padding.default)
            content[#content+1] = Row:new{heading, HSpan:new{width=space-heading:getSize().w}, action}
        end
        content[#content+1] = Span:new{width=Size.padding.default}
        local toc = chapter(p.ui.toc, r)
        if toc then line(toc, 19) end
        local pct = string.format("%.2f%%", 100 * r.page / pages):gsub("%.", ",")
        line(string.format("Страница %d из %d  ·  %s", r.page, pages, pct)
            .. (ahead and "  ·  дальше" or ""), 21, ahead)
        line((newer == side and "Новее  ·  " or "")..source, 18)
        if server and remote.kind ~= "exact" then
            line("Точное смещение недоступно", 17)
        end
        if server and remote.confirm then
            line(r.page == 1 and "Открыть страницу 1" or "Открыть начало блока на стр. "..r.page, 18, true)
        end
        local frame = Frame:new{padding=padding, bordersize=border, radius=Size.radius.button, content}
        body[#body+1] = Span:new{width=Size.padding.large}
        if equal then
            body[#body+1] = frame
        else
            -- InputContainer updates this same geometry on every repaint,
            -- including when the dialog is dragged. Gaps remain inert.
            local area = frame:getSize()
            body[#body+1] = Input:new{
                dimen=area, ges_events={TapPosition={Gesture:new{ges="tap", range=area}}},
                onTapPosition=function() choose(side); return true end,
                frame,
            }
        end
    end
    if not remote.empty then
        local source = cleanLabel(remote.device)
        if remote.own and (not source or source:lower():gsub(" ", "") == "go7") then source="BOOX Go 7" end
        section("server", remote, order == 1, (source or "Источник не указан").."  ·  "..updatedAt(remote.stamp))
    end
    local localLabel = "BOOX Go 7"
    if localTime then localLabel = localLabel.."  ·  "..updatedAt(localTime) end
    if pending and pending.xp == pos.xp and pending.at > 0 then
        localLabel = localLabel.."  ·  В очереди"..(localTime and "" or "  ·  "..updatedAt(pending.at))
    end
    section("local", pos, order == -1, localLabel)
    dialog:addWidget(body)
    return dialog
end

local function openComparedPosition(t, p, r)
    t.applying = true
    if applyPosition(p, t.pos, r) then
        return "applied", "Открыта позиция CrossPoint."
    end
    return "rollback", "Переход не подтверждён. Проверьте страницу."
end

-- Re-resolve the original address against the live EPUB. Never promote
-- an approximate heading or block to an exact match by reusing its page.
local function openShownPosition(t, p, shown)
    local pos = t.pos
    local r = {doc=pos.doc, id=pos.id, xp=shown.raw, pct=shown.pct, stamp=shown.stamp}
    if not resolveRemote(p, pos.doc, r) or not same(shown, r)
        or r.kind ~= shown.kind or r.confirm ~= shown.confirm then
        return "changed", "Место в книге изменилось. Сравните прогресс заново."
    end
    return openComparedPosition(t, p, r)
end

local function compareResult(t, r, choice, showChoice, p)
    local pos = t.pos
    local unconfirmed = "Запись не подтверждена. Сравните прогресс заново."
    if t.phase == "write" then
        if not r or not r.ack then return "unconfirmed", unconfirmed end
        t.phase, t.ack = "verify", r.ack
        return "next"
    end
    if not r then
        return "read failed", t.phase and unconfirmed or "Не удалось получить позицию CrossPoint."
    end
    if not r.empty then
        r.doc, r.id = pos.doc, pos.id
        if not resolveRemote(p, pos.doc, r) then
            return "invalid", "Не удалось найти позицию сервера в этом EPUB."
        end
    end
    if t.phase == "verify" then
        if r.kind ~= "exact" or not same(pos, r) or not r.own or r.stamp ~= t.ack then return "unconfirmed", unconfirmed end
        p.go7_anchor = pos
        safe(Queue.clear)(p, pos.id)
        confirmed(p, pos.id, pos.xp, r.stamp)
        return "confirmed", "Позиция BOOX сохранена на сервере."
    end
    if not choice then
        if r.kind == "exact" and same(pos, r) then
            p.go7_anchor = pos
            safe(Queue.clear)(p, pos.id)
            confirmed(p, pos.id, pos.xp, r.stamp)
        end
        return showChoice(r)
    end
    local old = choice.remote
    if not (old.empty and r.empty) and not (same(old, r) and old.raw == r.raw and old.stamp == r.stamp
        and old.pct == r.pct and old.own == r.own and old.device == r.device
        and old.source == r.source) then
        return "conflict", "Позиция на сервере изменилась. Сравните заново."
    end
    if choice.side == "server" and not r.empty then
        return openComparedPosition(t, p, r)
    end
    if choice.side ~= "local" or (r.kind == "exact" and same(pos, r)) then return "cancel", "Изменений нет." end
    t.phase = "write"
    return "next"
end

-- Installed at ReaderReady, after the EPUB guard has wrapped getProgress.
-- Only this KOReader's synchronous (non-Turbo) KOSync path is eligible.
local function transfers(p)
    local job
    local get, update = p.getProgress, p.updateProgress
    local function release(ticket)
        local ok = true
        if ticket.acquired and ticket.demand then ok = wifi("finish") end
        ticket.acquired = false
        if not ticket.auto and not ok and not sleeping() then notice("Проверьте отключение Wi-Fi.") end
        return ok
    end
    local function finish(reason)
        if not job then return false end
        local ticket = job
        job = nil
        if ticket.dispose then pcall(ticket.dispose) end
        local temporary = reason == "suspend" and ticket.acquired and wifi("temporary")
        local resume = (not ticket.auto or (ticket.prompt and reason == "dismiss"))
            and reason ~= "suspend" and reason ~= "close"
        -- Let unrelated work inherit a live connection before releasing it.
        -- Never transfer an expired loan or a cancelled selection.
        if resume and ticket.acquired and ticket.demand
            and (reason == "applied" or reason == "confirmed" or reason == "push" or reason == "pull") then
            safe(Queue.start)(p, ticket.pos.id, ticket)
            resume = false
        end
        local ok = release(ticket)
        if ticket.dialog then UI:close(ticket.dialog) end
        if ticket.wait then UI:close(ticket.wait) end
        log(ticket.auto and "auto end" or "manual end", reason, ok)
        -- Resume unrelated books, but never retry a cancelled or unconfirmed
        -- manual action on the current book.
        if resume then safe(Queue.start)(p, ticket.pos.id) end
        -- Sleeping during a conflict should not start another Wi-Fi session.
        return not ticket.auto or ticket.prompt, temporary
    end
    addActions(p, function() return job ~= nil or draining ~= nil end)

    local function guardedPush(pos)
        local remote = read(p, pos)
        if not remote or (remote.stamp or 0) < watermark(p, pos.id) then
            return "Не удалось сверить прогресс. Отправки не было."
        end
        if sleeping() or not connected() or not same(pos, snapshot(p)) then
            return "Отправка отменена."
        end
        if same(remote, pos) then
            p.go7_anchor = pos
            safe(Queue.clear)(p, pos.id)
            confirmed(p, pos.id, pos.xp, remote.stamp)
            log("manual already synced")
            return "Позиции совпадают."
        end
        local pending, disk = entry(p, pos.id)
        if queuePath and not disk then return "Не удалось прочитать очередь. Отправки не было." end
        if (pending and pending.conflict and p.go7_accepted ~= p.go7_anchor)
            or not same(remote, p.go7_anchor) or pos.doc:compareXPointers(remote.xp, pos.xp) ~= 1 then
            log("manual conflict")
            return "Позиции расходятся. Прогресс на сервере сохранён."
        end
        if not wifi("demand") or not wifi("ready") then return "Отправка отменена." end
        pcall(push, p, pos) -- A timeout can occur after the server commits.
        local check = connected() and not sleeping() and same(pos, snapshot(p)) and read(p, pos)
        if not check or not same(check, pos) or (check.stamp or 0) < (remote.stamp or 0) then
            return "Нет подтверждения. Сверьте прогресс перед повтором."
        end
        safe(Queue.clear)(p, pos.id)
        p.go7_anchor = pos
        confirmed(p, pos.id, pos.xp, check.stamp)
        return "Прогресс отправлен."
    end

    local function start(kind, trigger)
        Queue.stop("interactive")
        local auto = kind == "auto"
        if job and job.auto and not auto then finish("manual override") end
        if job then
            if not auto then notice("Идёт синхронизация.") end
            return
        end
        local pos, reason = snapshot(p)
        if not pos or sleeping() then
            if not auto then notice(reason or "Не удалось проверить позицию EPUB.") end
            return
        end
        if kind == "pull" and not p._epub_pull_guard then
            return notice("Не удалось включить защиту позиции EPUB.")
        end
        local compare = kind == "compare"
        local choice, poll
        local ticket = {auto=auto, compare=compare, pos=pos, tries=0, demand=wifi("demand")}
        ticket.prompts = auto and wifi("show_conflicts")
        job = ticket
        log(auto and "auto begin" or "manual begin", trigger or kind, pos.page)
        local function showWait()
            ticket.wait = require("ui/widget/infomessage"):new{
                text=choice and "Проверяю выбранную позицию…" or "Сравниваю с CrossPoint…",
                show_delay=0.4, dismissable=not choice, show_icon=false,
                dismiss_callback=function()
                    if job == ticket and ticket.wait then ticket.wait=nil; finish("dismiss") end
                end,
            }
            UI:show(ticket.wait)
        end
        if compare then showWait() end
        local function showChoice(remote, onDismiss)
            -- An exact match has only a Close button. Otherwise keep the
            -- connection through the choice and any required requests.
            if remote.kind == "exact" and same(pos, remote) then release(ticket) end
            ticket.loan = ticket.acquired and ticket.demand and wifi("temporary")
            local wait = ticket.wait
            ticket.wait = nil
            if wait then UI:close(wait) end
            ticket.prompt = onDismiss ~= nil
            ticket.applying = false
            local count = pos.doc:getPageCount()
            local function selectSide(side)
                if job ~= ticket or not ticket.dialog then return end
                if not side then
                    if onDismiss then safe(onDismiss)() end
                    return finish("dismiss")
                end
                local dialog = ticket.dialog
                ticket.dialog = nil
                -- A selection is now an explicit manual comparison. Keep the
                -- original snapshot and its Wi-Fi ownership, not its retry budget.
                choice = {side=side, remote=remote, count=count,
                    useShown=side == "server" and not remote.empty and freshChoice(remote)}
                auto, compare, trigger = false, true, nil
                ticket.auto, ticket.compare, ticket.prompt = false, true, false
                ticket.tries, ticket.retried = 0, nil
                UI:close(dialog)
                if job ~= ticket then return end
                if sleeping() or not same(pos, snapshot(p)) or count ~= pos.doc:getPageCount() then
                    finish("changed")
                    if not sleeping() then notice("Позиция изменилась. Сравните прогресс заново.") end
                    return
                end
                log("compare choice", side, choice.useShown and "shown" or "recheck")
                if not choice.useShown then showWait() end
                poll()
            end
            ticket.dialog = comparisonDialog(p, pos, remote, selectSide, function()
                if job == ticket and ticket.dialog then
                    if onDismiss then safe(onDismiss)() end
                    ticket.dialog=nil
                    finish("dismiss")
                end
            end, ticket.prompt)
            UI:show(ticket.dialog)
            return "waiting"
        end
        poll = function()
            if job ~= ticket then return end
            local ok, reason, message = pcall(function()
                local status, candidate, timedOut = pollWorker(ticket)
                if status == "timeout" then return "request timeout" end
                if status ~= "waiting" then
                    if sleeping() or p.ui.document ~= pos.doc or p.settings.auto_sync then return "cancel" end
                    if auto and not wifi("auto_pull") then return "disabled" end
                    if ticket.demand and not wifi("demand") then return "disabled" end
                end
                if status == "waiting" or status == "check" then
                    UI:scheduleIn(0.1, poll)
                    return "waiting"
                end
                if p.ui.rolling.current_page ~= pos.page or p:getLastProgress() ~= pos.xp then
                    local live = auto and snapshot(p)
                    if not live or not sameOpeningPoint(p, live, pos) then
                        return "moved", "Позиция изменилась. Синхронизация отменена."
                    end
                    pos, ticket.pos = live, live
                    log("auto address normalized", pos.page)
                end
                -- selectSide already checked the live file, position and page
                -- count. A recent explicit pull needs no Wi-Fi or second GET.
                if choice and choice.useShown then
                    return openShownPosition(ticket, p, choice.remote)
                end
                if ticket.result then
                    ticket.result, ticket.dispose = nil, nil
                    if timedOut and not ticket.retried then
                        -- Recheck position, opt-in and connectivity before one more GET.
                        ticket.retried = true
                        log(auto and "auto retry" or "compare retry")
                        UI:scheduleIn(1, poll)
                        return "waiting"
                    end
                    if compare then
                        if not same(pos, snapshot(p)) or (choice and choice.count ~= pos.doc:getPageCount()) then
                            return "changed", "Книга или позиция изменилась. Сравните заново."
                        end
                        local state, msg = compareResult(ticket, candidate, choice, showChoice, p)
                        if state == "next" then
                            ticket.retried = false
                            UI:scheduleIn(0.01, poll)
                            return "waiting"
                        end
                        return state, msg
                    end
                    ticket.applying = true
                    return applyAuto(p, pos, candidate, showChoice, ticket.prompts)
                end
                local changing = wifi("changing")
                -- The helper's 60s alarm can fire between requests as well as
                -- during the dialog. Repeat the preflight, never a submitted PUT.
                if choice and ticket.loan and ticket.acquired and not changing
                    and not wifi("ready") and wifi("temporary") == false then
                    if ticket.reconnected then return "expired" end
                    ticket.acquired, ticket.reconnected = false, true
                    if ticket.phase == "write" then ticket.phase = nil end
                    log("compare reconnect", ticket.phase or "read")
                end
                if not changing and not ticket.acquired then
                    if ticket.demand then
                        if wifi("borrow") then
                            ticket.acquired = true
                        elseif not wifi("changing") then
                            return "denied", "Не удалось запросить Wi-Fi."
                        end
                    elseif (auto or compare) and wifi("ready") then
                        ticket.acquired = true
                    else
                        return "offline", "Включите Wi-Fi или Wi-Fi по требованию."
                    end
                end
                if not ticket.acquired or changing or not connected() or not wifi("ready") then
                    -- Losing connectivity invalidates a previous comparison.
                    if ticket.phase == "write" then ticket.phase = nil end
                    if ticket.tries >= 60 then return "timeout", "Нет подключения к Wi-Fi." end
                    ticket.tries = ticket.tries + 1
                    UI:scheduleIn(0.25, poll)
                    return "waiting"
                end
                if not same(pos, snapshot(p)) then return "moved", "Позиция изменилась. Синхронизация отменена." end
                if auto or compare then
                    log(auto and "auto online" or "compare online", trigger or ticket.phase or "read")
                    ticket.result, ticket.dispose = worker(p, pos.id, ticket.phase == "write" and pos or nil, compare or ticket.prompts)
                    if not ticket.result then return "unavailable" end
                    ticket.ticks = 0
                    UI:scheduleIn(0.1, poll)
                    return "waiting"
                end
                log("manual online", kind)
                if kind == "pull" then
                    get(p, false, true)
                    return "pull"
                end
                return "push", guardedPush(pos)
            end)
            if not ok then reason, message = "error", "Ошибка синхронизации." end
            if reason == "waiting" then return end
            if job ~= ticket then return end
            if compare and not message then
                message = ticket.phase and "Запись не подтверждена. Сравните прогресс заново."
                    or "Не удалось сравнить прогресс. Повторите попытку."
            end
            if auto then
                -- Only a validated queue preflight may retry this book here.
                local skip
                if reason ~= "queued" then skip = pos.id end
                safe(Queue.start)(p, skip, ticket)
            end
            finish(reason)
            if message and not auto and not sleeping() then notice(message) end
        end
        if auto then UI:scheduleIn(0.25, poll) else poll() end
    end
    require("dispatcher"):registerAction("go7_compare_progress", {
        category="none", event="GoSevenCompareProgress", title="Сравнить прогресс", reader=true,
    })
    function p:onGoSevenCompareProgress()
        start("compare")
        return true
    end
    local function autoStart(trigger)
        if job then return end
        -- Never replace an unsent local change with an automatic pull.
        local pending, disk
        if p.go7_anchor and queuePath then
            pending, disk = entry(p, p.go7_anchor.id)
            if not disk then return log("auto deferred for unreadable queue") end
        end
        local enabled = wifi("auto_pull")
        if pending and not (enabled and wifi("show_conflicts")) then
            log("auto deferred for queue")
        elseif enabled then
            start("auto", trigger)
            if job then return end
        end
        Queue.start(p)
    end
    -- Catch even a turn followed by a return to the same page before the next poll.
    local function moved(page, offset)
        if p.go7_applying or (job and job.applying) then return end
        if job and (job.auto or job.compare) and (page ~= job.pos.page or (offset and offset ~= job.pos.offset)) then
            local auto = job.auto
            finish("moved")
            if auto then safe(Queue.start)(p) end
        end
        if page and page ~= p.go7_page then
            if p.go7_page then
                p.go7_last_move = os.time()
                -- ReaderRolling sets xpointer after dispatching PageUpdate.
                -- Only the latest turn in this document owns the display time.
                local change = {at=p.go7_last_move}
                p.go7_local_move = change
                local doc = p.ui.document
                UI:nextTick(function()
                    if p.go7_local_move ~= change or p.go7_closed or not p.ui or p.ui.document ~= doc then return end
                    local rolling = p.ui.rolling
                    if rolling and rolling.current_page == page then change.xp = rolling.xpointer end
                end)
            end
            p.go7_page = page
        end
    end
    p.go7_page = p.ui.rolling and p.ui.rolling.current_page
    local oldPage, oldPos = p.onPageUpdate, p.onPosUpdate
    function p:onPageUpdate(page, ...)
        moved(page)
        if oldPage then return oldPage(self, page, ...) end
    end
    function p:onPosUpdate(offset, page, ...)
        moved(page, offset)
        if oldPos then return oldPos(self, offset, page, ...) end
    end
    local function eligible(self, interactive)
        local d = self.ui.document
        return interactive and not self.settings.auto_sync and not UI.looper
            and d and d.file:lower():match("%.epub$") and self.ui.rolling
            and (self.settings.custom_server or ""):gsub("/$", "") == host
    end
    function p:getProgress(ensure, interactive)
        if eligible(self, interactive) then
            if wifi("demand") then return start("pull") end
            local id, reason = verifiedId(self)
            if not id then return notice(reason) end
        end
        Queue.stop("stock pull")
        return get(self, ensure, interactive)
    end
    function p:updateProgress(ensure, interactive, on_suspend)
        if not on_suspend and eligible(self, interactive) then
            local enabled = wifi("demand")
            if enabled == nil then return notice("GO7 Cover Sync недоступен. Отправка отменена.") end
            if enabled then return start("push") end
            local id, reason = verifiedId(self)
            if not id then return notice(reason) end
        end
        Queue.stop("stock push")
        return update(self, ensure, interactive, on_suspend)
    end
    return finish, autoStart, function() return job ~= nil end
end

local function attach(p)
    Queue.stop("new reader")
    if p.settings.auto_sync or UI.looper or p.onSuspend or p.onResume then return end
    if exists(dir.."2-go7-sleep-sync.lua") then return log("old sleep patch present") end
    local test=exists(testfile) or exists(testfile..".used")
    local armed,verify,suspended,pending
    local active,closed=false,false
    local cancel, autoStart, busy
    if not test and p.getProgress and p.updateProgress then
        cancel, autoStart, busy = transfers(p)
    end
    local function enter()
        if closed or not p.go7_anchor or p.settings.auto_sync or sleeping() then return end
        active=wifi("enter")
        log("enter",active)
    end
    local function leave()
        if active then log("leave",wifi("leave")) end
        active=false
    end
    local sleepJob
    local function stopSleep()
        local current = sleepJob
        sleepJob = nil
        if current and current.dispose then pcall(current.dispose) end
        if current and current.borrowed then
            -- A temporary sleep connection must never be restored on wake.
            local ok, finished = pcall(wifi,"sleep_finish")
            log("sleep temporary finish", ok and finished)
        end
        if current and current.started then
            log("sleep CPU release", wifi("sync_end"))
        end
    end
    local oldClose=p.onCloseDocument
    p.onCloseDocument=function(self,...)
        if closed then return end
        Queue.stop("close")
        if not test then safe(Queue.capture)(self) end
        closed=true
        self.go7_closed=true
        stopSleep()
        if cancel then cancel('close') end
        safe(leave)()
        if not test then safe(Queue.start)(self) end
        if oldClose then return oldClose(self,...) end
    end
    local function restore()
        if sleeping() then return end
        local accepted=wifi("restore")
        if pending or accepted then log("restore",accepted) end
        pending=false
    end
    local function turnOff()
        if not pending and connected() and sleeping() then
            pending=wifi("off")
            log("disable request",pending)
        end
    end
    local function prepare()
        restore()
        p.go7_session={username=p.settings.username,device=p.device_id}
        p.go7_confirmed=nil
        p.go7_anchor=snapshot(p)
        if not p.go7_anchor then return log("ineligible") end
        enter()
        if not wifi("ready") then log("helper disabled, missing or Wi-Fi off") end
        log(test and "test" or "ready",p.go7_anchor.page,"v1.3.2")
        if not test then safe(Queue.restore)(p, p.go7_anchor) end
        if active and autoStart then autoStart("open") end
        if not test or not exists(testfile) or exists(testfile..".used") then return end
        if not connected() or not wifi("ready") then return log("test unavailable") end
        local r=read(p,p.go7_anchor)
        if not same(p.go7_anchor,r) or math.abs(p.go7_anchor.pct-r.pct)>=0.01 then return log("test blocked") end
        armed=socket.gettime()+240
        log("READY")
    end
    UI:nextTick(safe(prepare))

    -- Follow successful manual KOSync pulls, including the EPUB guard. Never move the reader here.
    local original=p.syncToProgress
    if original and not test then
        p.syncToProgress=function(self,xp,...)
            local result=original(self,xp,...)
            safe(function()
                local now=snapshot(self)
                if now and now.xp==xp then p.go7_anchor=now end
            end)()
            return result
        end
    end
    -- A synchronous request during APP_CMD_PAUSE can make Android kill the
    -- reader while it waits for FocusEvent. Keep network I/O in a child.
    local function endSleep(reason)
        local borrowed = sleepJob and sleepJob.borrowed
        stopSleep()
        if reason then log(reason) end
        if not borrowed and not pending and sleeping() then log("delay 15s", wifi("delay")) end
    end
    local function sync(releasing)
        local pos=snapshot(p)
        if not pos or not p.go7_anchor or p.go7_anchor.id~=pos.id or p.go7_anchor.doc~=pos.doc then return endSleep() end
        log("Suspend",pos.page)
        if test then
            if not connected() then return endSleep("offline") end
            if not armed or socket.gettime()>armed or not same(p.go7_anchor,pos) or exists(testfile..".used")
                or not os.rename(testfile,testfile..".used") then return endSleep("test not armed") end
            armed=nil
        elseif same(pos, p.go7_anchor) and pos.xp == p.go7_confirmed then
            -- A confirmed, unchanged position has nothing to upload. A
            -- pending row still needs readback. Wake runs its own fresh GET.
            local row, disk = entry(p, pos.id)
            if not row and (disk or not queuePath) then
                if not releasing then turnOff() end
                return endSleep("skip confirmed unchanged")
            end
        elseif pos.xp~=p.go7_anchor.xp and sameHeading(p,pos,p.go7_anchor) then
            return endSleep("skip unchanged heading")
        elseif pos.xp~=p.go7_anchor.xp and pos.doc:compareXPointers(p.go7_anchor.xp,pos.xp)~=1 then
            return endSleep("skip backward")
        end
        local task = {ticks=0, waits=0, deadline=socket.gettime()+15}
        sleepJob = task
        -- Acquire before returning to Android and before enabling the adapter.
        -- Do not start a transfer with a missing helper or expired CPU hold.
        task.started = wifi("sync_begin")
        if not task.started then return endSleep("sleep CPU unavailable or disabled") end
        local function complete()
            if not task.borrowed then turnOff() end
            return endSleep()
        end
        local function step()
            if not suspended or closed or not sleeping() then return endSleep("skip changed") end
            -- The service starts asynchronously. Never block Android's focus event.
            if not task.held then
                if not wifi("sync_held") then
                    task.startPolls = (task.startPolls or 0) + 1
                    if task.startPolls >= 20 then return endSleep("sleep CPU timeout") end
                    return 0.1
                end
                task.held=true
                log("sleep CPU acquired")
            end
            if not task.online then
                if task.waits >= 60 or socket.gettime() >= task.deadline then
                    return endSleep("sleep connect timeout")
                end
                task.waits=task.waits+1
                if not task.borrowed then
                    -- If an automatic pull just released a temporary connection,
                    -- never treat the still-disconnecting radio as user-owned.
                    if releasing and (connected() or wifi("changing")) then return 0.25 end
                    if not connected() then
                        if test or not same(pos,snapshot(p)) or not wifi("sleep_borrow") then
                            return endSleep("offline")
                        end
                        task.borrowed=true
                        log("sleep temporary start")
                        return 0.25
                    end
                end
                if task.borrowed and not connected() then
                    if task.waits % 4 == 0 and not wifi("sleep_active") then return endSleep("sleep cancelled") end
                    return 0.25
                end
                task.online=true
            end
            if not task.result then
                -- Recheck the lease before each GET/PUT, not on every worker tick.
                local check = task.borrowed and "sleep_active" or "sleeping"
                if not connected() or not wifi("sync_held") or not wifi(check) or not same(pos,snapshot(p)) then
                    return endSleep("helper or position changed")
                end
                if task.write and not test then
                    local row, disk = entry(p, pos.id)
                    if queuePath and not disk then return endSleep("queue unreadable") end
                    if row and row.conflict and p.go7_accepted ~= p.go7_anchor then
                        return endSleep("queue needs comparison")
                    end
                end
                task.result, task.dispose = worker(p, pos.id, task.write and pos or nil)
                if not task.result then return endSleep("worker unavailable") end
                task.ticks=0
                return 0.1
            end
            local done, r, timeout = task.result()
            if not done then
                task.ticks=task.ticks+1
                if task.ticks>=120 then return endSleep("worker timeout") end
                return 0.1
            end
            task.result, task.dispose = nil, nil
            if task.write then
                if not test then
                    -- A successful response may represent an ignored write,
                    -- and a lost response may represent a committed write.
                    task.write, task.checking = nil, true
                    return 0.1
                end
                if not r or not r.ack then return endSleep("unconfirmed") end
                verify=r.ack
                p.go7_anchor=pos
                return complete()
            end
            if timeout and not task.retried and not task.checking then
                task.retried=true
                log("sleep GET retry")
                return 1
            end
            if not r then return endSleep("GET unavailable or invalid") end
            if r.stamp < math.max(watermark(p, pos.id), task.preflight or 0) then return endSleep("stale GET") end
            r.doc, r.id, r.page = pos.doc, pos.id, locate(pos.doc,r.xp)
            if not r.page then return endSleep("invalid address") end
            log("GET",pos.page,r.page,"exact",same(pos,r),"own",r.own,"ts",r.stamp)
            if not test and same(pos,r) then
                p.go7_anchor=pos
                safe(Queue.clear)(p, pos.id)
                confirmed(p, pos.id, pos.xp, r.stamp)
                log(task.checking and "sleep verified" or "already synced")
                return complete()
            end
            if task.checking then return endSleep("sleep unconfirmed") end
            if not same(p.go7_anchor,r) or (test and (not same(pos,r)
                or math.abs(pos.pct-r.pct)>=0.01)) then return endSleep("skip conflict") end
            -- Only one PUT, after checking the session, position and radio again.
            task.write,task.preflight=true,r.stamp
            return 0.01
        end
        local function poll()
            if sleepJob ~= task then return end
            local ok, wait = pcall(step)
            if not ok then return endSleep("sync error") end
            if wait then UI:scheduleIn(wait,poll) end
        end
        -- Release the focus event before starting a network worker.
        UI:scheduleIn(0.1,poll)
    end
    p.onSuspend=safe(function()
        if closed or suspended then return end
        -- A successful borrow can also mean Wi-Fi was already on.
        local loan = draining and draining.borrowed and wifi("temporary")
        Queue.stop("suspend")
        local interrupted, releasing
        if cancel then interrupted, releasing = cancel("suspend") end
        releasing = releasing or loan
        if p.settings.auto_sync or not sleeping() then
            leave()
            return log("skip awake or disabled")
        end
        if not active then return end
        suspended=true
        if interrupted then return end
        if not pcall(sync,releasing) then endSleep("sync error") end
    end)
    p.onResume=safe(function()
        if closed then return end
        -- Android may repeat resume without a suspend. WifiProvider.enter
        -- cleans up old loans and would disconnect the current transfer.
        if not suspended and (draining or (busy and busy())) then return end
        stopSleep()
        local wasAsleep=suspended
        suspended=false
        restore()
        enter()
        if wasAsleep then
            if active and autoStart then autoStart("wake") end
            UI:scheduleIn(1,safe(function()
                if not suspended and not connected() then restore() end
            end))
        end
        if not wasAsleep and active and not test and not (busy and busy()) then safe(Queue.start)(p) end
        if not verify then return end
        local stamp=verify
        verify=nil
        UI:scheduleIn(6,safe(function()
            local pos=snapshot(p)
            local r=pos and connected() and read(p,pos)
            log("verified",r and r.own and same(pos,r) and r.stamp==stamp or false)
        end))
    end)
end
require("userpatch").registerPatchPluginFunc("kosync",function(plugin)
    if plugin.go7_cover_loaded then return end
    plugin.go7_cover_loaded=true
    installGuard(plugin)
    local ready=plugin.onReaderReady
    function plugin:onReaderReady(...)
        ready(self,...)
        safe(attach)(self)
    end
end)
