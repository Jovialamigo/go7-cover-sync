-- SPDX-License-Identifier: AGPL-3.0-or-later
-- GO7 Cover Sync 0.3 (experimental). KOReader Android / EPUB / CrossPoint.
-- Requires local.go7.sleepwifi 0.3 and native Wi-Fi off on sleep. Keep KOReader auto-sync off.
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
            return false
        end
        return success and result == true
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
    return {doc=d,id=id,xp=xp,page=page,pct=pct}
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

local function attach(p)
    if p.settings.auto_sync or UI.looper or p.onSuspend or p.onResume then return end
    if exists(dir.."2-go7-sleep-sync.lua") then return log("old sleep patch present") end
    local test=exists(testfile) or exists(testfile..".used")
    local anchor,armed,verify,suspended,pending
    local active,closed=false,false
    local function enter()
        if closed or not anchor or p.settings.auto_sync or sleeping() then return end
        active=wifi("enter")
        log("enter",active)
    end
    local function leave()
        if active then log("leave",wifi("leave")) end
        active=false
    end
    local oldClose=p.onCloseDocument
    p.onCloseDocument=function(self,...)
        closed=true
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
        log(test and "test" or "ready",anchor.page,"v0.3")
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
    local function sync()
        local pos=snapshot(p)
        if not pos or not anchor or anchor.id~=pos.id or anchor.doc~=pos.doc then return end
        log("Suspend",pos.page)
        if not connected() then return log("offline") end
        if test then
            if not armed or socket.gettime()>armed or not same(anchor,pos) or exists(testfile..".used")
                or not os.rename(testfile,testfile..".used") then return log("test not armed") end
            armed=nil
        else
            if pos.xp~=anchor.xp and pos.doc:compareXPointers(anchor.xp,pos.xp)~=1 then return log("skip backward") end
        end
        if not wifi("sleeping") then return log("helper not ready") end
        local remote=read(p,pos)
        if not remote then return end
        if not test and same(pos,remote) then
            anchor=pos
            log("already synced")
            turnOff()
            return
        end
        if not same(anchor,remote) or (test and (not same(pos,remote)
            or math.abs(pos.pct-remote.pct)>=0.01)) then return log("skip conflict") end
        if not same(pos,snapshot(p)) or not connected() or not sleeping() then return log("skip changed") end
        local ack=push(p,pos)
        if not ack then return log("unconfirmed") end
        anchor=pos
        if test then verify=ack end
        turnOff()
    end
    p.onSuspend=safe(function()
        if closed or suspended then return end
        if p.settings.auto_sync or not sleeping() then
            leave()
            return log("skip awake or disabled")
        end
        if not active then return end
        suspended=true
        local success=pcall(sync)
        if not success then log("sync error") end
        -- Time starts only after the attempt finishes. No second upload.
        if not pending and sleeping() then
            log("delay 15s",wifi("delay"))
        end
    end)
    p.onResume=safe(function()
        if closed then return end
        local wasAsleep=suspended
        suspended=false
        restore()
        enter()
        if wasAsleep then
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
