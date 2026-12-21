-- SPDX-License-Identifier: AGPL-3.0-or-later
-- GO7 Cover Sync 0.7 (experimental). KOReader Android / EPUB / CrossPoint.
-- Requires local.go7.sleepwifi 0.7 and native Wi-Fi off on sleep. Keep KOReader auto-sync off.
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

local function locate(d,xp)
    if type(xp)~="string" or #xp==0 or #xp>4096 or not d:isXPointerInDocument(xp) then return end
    local n=d:getPageFromXPointer(xp)
    if n and n>=1 and n<=d:getPageCount() then return n end
end
local function snapshot(p)
    local d,s=p.ui and p.ui.document,p.settings
    if not d or not p.ui.rolling or not d.file:lower():match("%.epub$") or UI.looper
        or s.auto_sync or not s.username or not s.userkey or not p.device_id
        or (s.custom_server or ""):gsub("/$","")~=host then return end
    local id,xp,page,pct=p:getDocumentDigest(),p:getLastProgress(),d:getCurrentPage(),p:getLastPercent()
    if not id or not page or not pct or not (pct>=0 and pct<=1)
        or page~=p.ui.rolling.current_page or locate(d,xp)~=page then return end
    return {doc=d,id=id,xp=xp,page=page,pct=pct,offset=p.ui.rolling.current_pos}
end
local function same(a,b)
    return a and b and a.doc==b.doc and a.id==b.id and a.xp==b.xp and a.page==b.page
end
local function client(p)
    local c=require("KOSyncClient"):new{custom_url=host,service_spec=p.path.."/api.json"}
    -- Only this instance uses the longer timeout. Keep KOSync defaults intact.
    local raw=c.client
    local net=require("socketutil")
    local adapter={}
    function adapter:reset_middlewares(...) return raw:reset_middlewares(...) end
    function adapter:enable(...) return raw:enable(...) end
    local function request(method,verb,payload)
        local b,t=net.block_timeout,net.total_timeout
        net:set_timeout(6,9)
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
local function push(p,pos)
    local c=client(p)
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
            category="none", event=event, title=title, reader=true,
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
    action("on", "GoSevenWifiOn", "enable", "Включить Wi-Fi")
    action("off", "GoSevenWifiOff", "disable", "Выключить Wi-Fi")
    action("toggle", "GoSevenWifiToggle", "toggle", "Переключить Wi-Fi")
end

-- Keep network I/O off KOReader's UI thread. The child never touches JNI, CRE
-- or UI. A bounded one-way pipe carries only a candidate, never credentials.
local function worker(p, id, upload)
    local util = require("ffi/util")
    local json = require("json")
    local function fetch()
        if upload then
            local ack = push(p, upload)
            return ack and json.encode{ack=ack} or ""
        end
        local result = ""
        local reader = client(p)
        reader:get_progress(p.settings.username, p.settings.userkey, id, function(ok, b)
            if not ok or type(b) ~= "table" or b.document ~= id then return end
            if type(b.progress) ~= "string" or #b.progress > 4096 then return end
            local pct, stamp = tonumber(b.percentage), tonumber(b.timestamp)
            if not pct or not (pct >= 0 and pct <= 1) or not stamp or stamp <= 0 then return end
            result = json.encode{xp=b.progress, pct=pct, stamp=stamp, own=b.device_id == p.device_id}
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

-- Keep only the newest confirmed server timestamp per document. A reader
-- deliberately moving back must not be pulled forward by an old response.
local function watermark(id, stamp)
    if not G_reader_settings then return 0 end
    local key = "go7_progress_stamps"
    local saved = G_reader_settings:readSetting(key, {})
    local old = tonumber(saved[id]) or 0
    if stamp and stamp > old then
        saved[id] = stamp
        G_reader_settings:saveSetting(key, saved)
    end
    return old
end

local function applyAuto(p, pos, r, getAnchor, setAnchor)
    if not r then return "unavailable" end
    local d = pos.doc
    local page = locate(d, r.xp)
    if not page or (page == 1 and r.pct*d:getPageCount() > 1.5) then return "invalid" end
    if page == pos.page and r.xp == pos.xp then
        setAnchor(pos)
        watermark(pos.id, r.stamp)
        return "equal"
    end
    if r.own then return "own" end
    if r.stamp <= watermark(pos.id) or r.stamp <= (p.go7_last_move or 0) then return "stale" end
    if page < pos.page or d:compareXPointers(pos.xp, r.xp) ~= 1 then return "behind" end
    if p.ui.rolling.xpointer ~= pos.xp or not same(pos, snapshot(p)) or sleeping()
        or not wifi("auto_pull") then return "cancel" end
    local previous = getAnchor()
    local ok, now = pcall(function()
        p:syncToProgress(r.xp)
        return snapshot(p)
    end)
    if not ok or not now or now.xp ~= r.xp or now.page ~= page or now.doc ~= d then
        if p.ui.document == d then pcall(p.syncToProgress, p, pos.xp) end
        setAnchor(previous)
        return "rollback"
    end
    setAnchor(now)
    watermark(pos.id, r.stamp)
    log("auto applied", pos.page, now.page)
    return "advanced"
end

-- Installed at ReaderReady, after the EPUB guard has wrapped getProgress.
-- Only this KOReader's synchronous (non-Turbo) KOSync path is eligible.
local function transfers(p, getAnchor, setAnchor)
    local job
    local get, update = p.getProgress, p.updateProgress
    local function finish(reason)
        if not job then return false end
        local ticket = job
        job = nil
        if ticket.dispose then pcall(ticket.dispose) end
        local temporary = ticket.acquired and wifi("temporary")
        local ok = true
        if ticket.acquired and ticket.demand then ok = wifi("finish") end
        log(ticket.auto and "auto end" or "manual end", reason, ok)
        if not ticket.auto and not ok and not sleeping() then notice("Проверьте отключение Wi-Fi.") end
        return not ticket.auto, temporary
    end
    addActions(p, function() return job ~= nil end)

    local function guardedPush(pos)
        local remote = read(p, pos)
        if not remote then return "Не удалось сверить прогресс. Отправки не было." end
        if sleeping() or not connected() or not same(pos, snapshot(p)) then
            return "Отправка отменена."
        end
        if same(remote, pos) then
            setAnchor(pos)
            log("manual already synced")
            return "Позиции совпадают."
        end
        if not same(remote, getAnchor()) or pos.doc:compareXPointers(remote.xp, pos.xp) ~= 1 then
            log("manual conflict")
            return "Позиции расходятся. Прогресс на сервере сохранён."
        end
        if not wifi("demand") or not wifi("ready") then return "Отправка отменена." end
        local stamp = push(p, pos)
        if not stamp then return "Нет подтверждения. Сверьте прогресс перед повтором." end
        setAnchor(pos)
        watermark(pos.id, stamp)
        return "Прогресс отправлен."
    end

    local function start(kind, trigger)
        local auto = kind == "auto"
        if job and job.auto and not auto then finish("manual override") end
        if job then
            if not auto then notice("Идёт синхронизация.") end
            return
        end
        local pos = snapshot(p)
        if not pos or sleeping() then
            if not auto then notice("Не удалось проверить позицию EPUB.") end
            return
        end
        if kind == "pull" and not p._epub_pull_guard then
            return notice("Для загрузки нужен патч защиты позиции EPUB.")
        end
        local ticket = {auto=auto, pos=pos, tries=0, demand=wifi("demand")}
        job = ticket
        log(auto and "auto begin" or "manual begin", trigger or kind, pos.page)
        local function poll()
            if job ~= ticket then return end
            local ok, reason, message = pcall(function()
                if sleeping() or p.ui.document ~= pos.doc or p.settings.auto_sync then return "cancel" end
                if auto and not wifi("auto_pull") then return "disabled" end
                if ticket.demand and not wifi("demand") then return "disabled" end
                if p.ui.rolling.current_page ~= pos.page or p:getLastProgress() ~= pos.xp then
                    return "moved", "Позиция изменилась. Синхронизация отменена."
                end
                if ticket.result then
                    local done, candidate, timedOut = ticket.result()
                    if not done then
                        if ticket.reads >= 120 then return "request timeout" end
                        ticket.reads = ticket.reads + 1
                        UI:scheduleIn(0.1, poll)
                        return "waiting"
                    end
                    if timedOut and not ticket.retried then
                        -- Recheck position, opt-in and connectivity before one more GET.
                        ticket.retried = true
                        ticket.result, ticket.dispose = nil, nil
                        log("auto retry")
                        UI:scheduleIn(1, poll)
                        return "waiting"
                    end
                    ticket.applying = true
                    return applyAuto(p, pos, candidate, getAnchor, setAnchor)
                end
                local changing = wifi("changing")
                if not changing and not ticket.acquired then
                    if ticket.demand then
                        if wifi("borrow") then
                            ticket.acquired = true
                        elseif not wifi("changing") then
                            return "denied", "Не удалось запросить Wi-Fi."
                        end
                    elseif auto and wifi("ready") then
                        ticket.acquired = true
                    else
                        return "offline"
                    end
                end
                if not ticket.acquired or not connected() or not wifi("ready") then
                    if ticket.tries >= 60 then return "timeout", "Нет подключения к Wi-Fi." end
                    ticket.tries = ticket.tries + 1
                    UI:scheduleIn(0.25, poll)
                    return "waiting"
                end
                if not same(pos, snapshot(p)) then return "moved", "Позиция изменилась. Синхронизация отменена." end
                if auto then
                    log("auto online", trigger)
                    ticket.result, ticket.dispose = worker(p, pos.id)
                    if not ticket.result then return "unavailable" end
                    ticket.reads = 0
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
            finish(reason)
            if message and not auto and not sleeping() then notice(message) end
        end
        if auto then UI:scheduleIn(0.25, poll) else poll() end
    end
    local function autoStart(trigger)
        if not job and wifi("auto_pull") then start("auto", trigger) end
    end
    -- Catch even a turn followed by a return to the same page before the next poll.
    local function moved(page, offset)
        if job and job.applying then return end
        if job and job.auto and (page ~= job.pos.page or (offset and offset ~= job.pos.offset)) then
            finish("moved")
        end
        if page and page ~= p.go7_page then
            if p.go7_page then p.go7_last_move = os.time() end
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
        if eligible(self, interactive) and wifi("demand") then return start("pull") end
        return get(self, ensure, interactive)
    end
    function p:updateProgress(ensure, interactive, on_suspend)
        if not on_suspend and eligible(self, interactive) then
            local enabled = wifi("demand")
            if enabled == nil then return notice("GO7 Cover Sync недоступен. Отправка отменена.") end
            if enabled then return start("push") end
        end
        return update(self, ensure, interactive, on_suspend)
    end
    return finish, autoStart
end

local function attach(p)
    if p.settings.auto_sync or UI.looper or p.onSuspend or p.onResume then return end
    if exists(dir.."2-go7-sleep-sync.lua") then return log("old sleep patch present") end
    local test=exists(testfile) or exists(testfile..".used")
    local anchor,armed,verify,suspended,pending
    local active,closed=false,false
    local cancel, autoStart
    if not test and p.getProgress and p.updateProgress then
        cancel, autoStart = transfers(p, function() return anchor end, function(pos) anchor = pos end)
    end
    local function enter()
        if closed or not anchor or p.settings.auto_sync or sleeping() then return end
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
            log("sleep temporary finish", wifi("sleep_finish"))
        end
    end
    local oldClose=p.onCloseDocument
    p.onCloseDocument=function(self,...)
        closed=true
        stopSleep()
        if cancel then cancel('close') end
        safe(leave)()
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
        anchor=snapshot(p)
        if not anchor then return log("ineligible") end
        enter()
        if not wifi("ready") then log("helper disabled, missing or Wi-Fi off") end
        log(test and "test" or "ready",anchor.page,"v0.7")
        if active and autoStart then autoStart("open") end
        if not test or not exists(testfile) or exists(testfile..".used") then return end
        if not connected() or not wifi("ready") then return log("test unavailable") end
        local r=read(p,anchor)
        if not same(anchor,r) or math.abs(anchor.pct-r.pct)>=0.01 then return log("test blocked") end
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
                if now and now.xp==xp then anchor=now end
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
        if not pos or not anchor or anchor.id~=pos.id or anchor.doc~=pos.doc then return endSleep() end
        log("Suspend",pos.page)
        if test then
            if not connected() then return endSleep("offline") end
            if not armed or socket.gettime()>armed or not same(anchor,pos) or exists(testfile..".used")
                or not os.rename(testfile,testfile..".used") then return endSleep("test not armed") end
            armed=nil
        elseif pos.xp~=anchor.xp and pos.doc:compareXPointers(anchor.xp,pos.xp)~=1 then
            return endSleep("skip backward")
        end
        local task = {ticks=0, waits=0, deadline=socket.gettime()+15}
        sleepJob = task
        local function complete()
            if not task.borrowed then turnOff() end
            return endSleep()
        end
        local function step()
            if not suspended or closed or not sleeping() then return endSleep("skip changed") end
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
                if not connected() or not wifi(check) or not same(pos,snapshot(p)) then
                    return endSleep("helper or position changed")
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
                if not r or not r.ack then return endSleep("unconfirmed") end
                anchor=pos
                if test then verify=r.ack else watermark(pos.id,r.ack) end
                return complete()
            end
            if timeout and not task.retried then
                task.retried=true
                log("sleep GET retry")
                return 1
            end
            if not r then return endSleep("GET unavailable or invalid") end
            r.doc, r.id, r.page = pos.doc, pos.id, locate(pos.doc,r.xp)
            if not r.page then return endSleep("invalid address") end
            log("GET",pos.page,r.page,"exact",same(pos,r),"own",r.own,"ts",r.stamp)
            if not test and same(pos,r) then
                anchor=pos
                log("already synced")
                return complete()
            end
            if not same(anchor,r) or (test and (not same(pos,r)
                or math.abs(pos.pct-r.pct)>=0.01)) then return endSleep("skip conflict") end
            -- Only one PUT, after checking the session, position and radio again.
            task.write=true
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
        local interrupted, releasing
        if cancel then interrupted, releasing = cancel("suspend") end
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
    local ready=plugin.onReaderReady
    function plugin:onReaderReady(...)
        ready(self,...)
        safe(attach)(self)
    end
end)
