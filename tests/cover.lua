-- Test the production Lua script with mock JNI, network, KOReader and server.
local active,scheduled,register,events,mode,current,server,test,used,awake,owned,radio
package.loaded.userpatch={registerPatchPluginFunc=function(name,f) register=f end}
package.loaded.util={partialMD5=function(file)
    assert(file=="mock.epub")
    if mode=="unreadable" then error("I/O") end
    if mode=="missing" then return nil end
    if mode=="mismatch" or mode=="legacy mismatch" or mode=="wrong push"
        or (mode=="replaced" and events:find("get ")) then return "another" end
    return "id"
end}
package.loaded.device={model="Go7"}
package.loaded.socket={gettime=function() return 100 end}
package.loaded.datastorage={getPatchesDir=function() return "mock" end}
package.loaded["ui/uimanager"]={nextTick=function(_,f) f() end,scheduleIn=function(_,_,f) f() end}
local tasks,temporary,actions
local actionInfo={}
package.loaded.dispatcher={registerAction=function(_,key,a)
    actions[key]=a.event
    actionInfo[key]=a
end}
package.loaded["ui/widget/infomessage"]={new=function(_,t) return t end}
package.loaded["ui/uimanager"].show=function() end
local function note(s) events=events..s.." " end
local j={env={[0]={NewStringUTF=function(_,s) return s end,ExceptionCheck=function() return 0 end}}}
function j:callObjectMethod(obj,method,sig,...)
    if method=="getSystemService" then return "power" end
    if method=="getContentResolver" then return "resolver" end
    local name,op,arg,extras=...
    assert(obj=="resolver" and method=="call" and name=="local.go7.sleepwifi" and not arg and not extras)
    if mode=="no helper" then return nil end
    local ready=mode~="disabled"
    if op=="sync_begin" or op=="sync_held" then return {ok=not awake and ready} end
    if op=="sync_end" then return {ok=true} end
    if op=="demand" then return {ok=mode~="legacy" and mode~="legacy mismatch"} end
    if op=="borrow" then
        if mode=="denied" then return {ok=false} end
        temporary=not radio
        if temporary then note("start") radio=true end
        return {ok=true}
    end
    if op=="finish" then
        if temporary then note("finish") radio=false temporary=false end
        return {ok=true}
    end
    if op=="enable" or op=="disable" or op=="toggle" then
        radio=op=="enable" or (op=="toggle" and not radio)
        note(op)
        return {ok=true}
    end
    if op=="enter" then active=awake and ready; return {ok=active} end
    if op=="leave" then active=false; scheduled=false; return {ok=true} end
    if op=="delay" and not awake and ready and radio then
        note("delay")
        scheduled=true
        return {ok=true}
    end
    if op=="restore" and awake then scheduled=false end
    if op=="temporary" then return {ok=temporary} end
    if op=="ready" then return {ok=awake and ready and radio} end
    if op=="sleeping" then return {ok=not awake and ready} end
    if op=="off" and not awake and ready then
        note("off")
        if mode=="refusal" then return {ok=false} end
        radio=false; owned=true
        return {ok=true}
    end
    if op=="restore" and awake and owned then
        note("on")
        radio=true; owned=false
        return {ok=true}
    end
    return {ok=false}
end
function j:callBooleanMethod(obj,m)
    if m=="isInteractive" then return awake end
    return obj.ok
end
package.loaded.android={jni={context=function(_,_,fn) return fn(j) end},app={activity={sdkVersion=33}},
    getNetworkInfo=function() return (mode=="offline" or not radio) and "0" or "1","1" end}
-- Two malformed addresses resolve to the same parent. Keep their wire
-- addresses distinct when rechecking the user's choice.
local block="/body/DocFragment[2]/body/p[1]"
local heading="/body/DocFragment[2]/body/h1[1]/text()[1]."
local function wire(value)
    if mode=="block" or mode=="block changed" then return block.."/text().999" end
    if mode=="heading" then return heading.."999" end
    if mode=="bad address" then return "/body/unknown" end
    return tostring(value)
end
local function number(xp)
    if xp==block or xp=="/body/DocFragment[2]/body/h1[1]" or xp==heading.."0" then return 12 end
    return tonumber(xp)
end
local function pointer(value)
    if value==12 and (mode=="block" or mode=="block changed") then return block end
    if value==12 and mode=="heading" then return heading.."0" end
    return tostring(value)
end
local d={file="mock.epub",getCurrentPage=function() return math.floor(current) end,
    isXPointerInDocument=function(_,xp) return number(xp)~=nil end,
    getPageCount=function() return 100 end,
    compareXPointers=function(_,a,b) return number(a)<number(b) and 1 or -1 end,
    getPageFromXPointer=function(_,xp) return math.floor(number(xp)) end}
local net={block_timeout=2,total_timeout=5}
function net:set_timeout(b,t) self.block_timeout,self.total_timeout=b,t end
package.loaded.socketutil=net
local raw={}
function raw:reset_middlewares() assert(self==raw) end
function raw:enable(name) assert(self==raw and name=="GinClient") end
function raw:get_progress(payload)
    assert(self==raw and payload=="id" and net.block_timeout==6 and net.total_timeout==9)
    if mode=="read timeout" or (mode=="temporary timeout" and events=="start get ") then error("timeout") end
    return 200
end
function raw:update_progress(payload)
    assert(self==raw and payload=="id" and net.block_timeout==6 and net.total_timeout==9)
    if mode=="write timeout" then error("wantread") end
    return 200
end
local client={}
function client:get_progress(u,k,id,cb)
    self.client:reset_middlewares()
    self.client:enable("GinClient")
    note("get")
    local ok, response = pcall(self.client.get_progress, self.client, id)
    if not ok and (mode=="temporary timeout" or mode=="read timeout") then return cb(false,nil) end
    assert(ok and response==200)
    if mode=="wake GET" then awake=true end
    cb(mode~="GET failed",{document=mode=="wrong" and "other" or id,progress=wire(server),percentage=server/100,timestamp=2,device_id="mock"})
end
function client:update_progress(u,k,id,meta,xp,pct,name,device,cb)
    note("put")
    assert(self.client:update_progress(id)==200)
    assert(meta==nil and xp==tostring(current))
    if mode=="wake PUT" then awake=true end
    if mode~="bad" and mode~="bad id" then server=tonumber(xp) end
    cb(true,mode=="bad" and 202 or 200,{document=mode=="bad id" and "other" or id,timestamp=2})
end
package.loaded.KOSyncClient={new=function() return setmetatable({client=raw},{__index=client}) end}
local tickUs=100000000
package.loaded["ui/time"]={
    boottime_or_monotonic=function() return tickUs end,
    s=function(seconds) return seconds*1000000 end,
}
dofile("2-go7-cover-sync.lua")
io.open=function(path)
    if path=="mock/go7-cover.test" and test and not used or path=="mock/go7-cover.test.used" and used then return {close=function() end} end
end
os.rename=function() used=true return true end
-- Execute the worker against a fake pipe. Network reads are the same mocked
-- KOSync requests as the sleep tests. Pump a tick at a time to interleave input.
local data, worker, collected, ui = nil, false, false, package.loaded["ui/uimanager"]
package.loaded.json = {
    encode=function(t) data=t return "payload" end,
    decode=function(bytes) assert(bytes=="payload") return data end,
}
package.loaded["ffi/util"] = {
    runInSubProcess=function(f)
        if mode=="fork error" then return false end
        worker=true
        collected=false
        f(91,2)
        return 91,1
    end,
    writeToFD=function(fd,s) assert(fd==2) worker=s end,
    readAllFromFD=function(fd) assert(fd==1) collected=true return worker end,
    isSubProcessDone=function() return mode~="hang" or worker=="cancelled" end,
    terminateSubProcess=function() worker="cancelled" end,
}
local function run(m,localPage,remote,expected,testing)
    events,mode,current,server,test,used="",m,10,10,testing,false
    active,scheduled=false,false
    awake,owned,radio=true,false,true
    local p={path="mock",onReaderReady=function() end,settings={auto_sync=m=="auto",username="mock",userkey="mock",
        custom_server="https://sync.crosspointreader.com"},ui={document=d,rolling={current_page=10}},
        device_id="mock",getDocumentDigest=function() return "id" end,
        getLastProgress=function() return pointer(current) end,getLastPercent=function() return current/100 end,
        syncToProgress=function(self,xp) current=tonumber(xp) self.ui.rolling.current_page=current end}
    register(p)
    p:onReaderReady()
    if m=="manual" then p:syncToProgress("12") end
    current,server,p.ui.rolling.current_page=localPage,remote,math.floor(localPage)
    awake=m=="awake"
    if p.onSuspend then
        p:onSuspend()
        p:onSuspend()
        if m=="awake" then assert(not active) end
        awake=true
        p:onResume()
        assert(not scheduled)
        if m=="awake" then assert(active) end
        if testing then awake=false; p:onSuspend() end
        p:onCloseDocument()
        assert(not active and not scheduled)
    end
    assert(net.block_timeout==2 and net.total_timeout==5)
    assert(events==expected and not owned and radio,m.." got "..events)
    print("ok",m)
end
run("mismatch",15,10,"")
run("unreadable",15,10,"")
run("missing",15,10,"")
run("replaced",15,10,"get delay ")
run("forward",15,10,"get put get off on ")
run("within page",10.2,10,"get put get off on ")
run("manual",14,12,"get put get off on ")
run("ahead",15,16,"get delay ")
run("conflict",15,11,"get delay ")
run("unchanged",10,10,"get off on ")
run("already synced",15,15,"get off on ")
run("rewind",8,10,"delay ")
run("bad",13,10,"get put get delay ")
run("bad id",13,10,"get put get delay ")
run("wrong",13,10,"get delay ")
run("GET failed",13,10,"get delay ")
run("awake",13,10,"")
run("wake GET",13,10,"get ")
run("wake PUT",13,10,"get put ")
run("offline",13,10,"delay ")
run("auto",13,10,"")
run("disabled",13,10,"")
run("no helper",13,10,"")
run("refusal",13,10,"get put get off delay ")
run("test match",10,10,"get get put off on get delay ",true)
run("test moved",12,10,"get delay delay ",true)
run("test remote moved",10,12,"get get delay delay ",true)
run("test same page other offset",10,10.1,"get get delay delay ",true)
run("read timeout",15,10,"get get delay ")
run("write timeout",15,10,"get put get delay ")

local function demand(m, exp)
    events,mode,current,server,test,used="",m,10,10,false,false
    active,scheduled,awake,owned,radio=false,false,true,false,m=="connected"
    tasks,temporary,actions={},false,{}
    local ui=package.loaded["ui/uimanager"]
    ui.scheduleIn=function(_,_,f) table.insert(tasks,f) end
    local p={path="mock",onReaderReady=function() end,settings={username="m",userkey="m",
        custom_server="https://sync.crosspointreader.com"},ui={document=d,rolling={current_page=10}},
        device_id="mock",getDocumentDigest=function() return "id" end,
        getLastProgress=function() return pointer(current) end,getLastPercent=function() return current/100 end,
        _epub_pull_guard=m~="no guard",getProgress=function(_,ensure,interactive)
            if m=="legacy" then assert(ensure) note("original") return end
            assert(not ensure and interactive)
            note("pull")
            if m=="error" then error("network") end
        end,updateProgress=function() error("unguarded push") end}
    register(p)
    p:onReaderReady()
    if m=="filename" then p.settings.checksum_method=1 end
    if m=="nil digest" then p.getDocumentDigest=function() return nil end end
    if m=="legacy mismatch" or m=="wrong push" or m=="filename" or m=="nil digest" then
        p:updateProgress(true,true)
        p:getProgress(true,true)
    elseif m=="gestures" then
        local expected={
            go7_wifi_on={"GoSevenWifiOn","Wifi включить (plugin)"},
            go7_wifi_off={"GoSevenWifiOff","Wifi выключить (plugin)"},
            go7_wifi_toggle={"GoSevenWifiToggle","Wifi переключить (plugin)"},
        }
        for key, pair in pairs(expected) do
            local a=actionInfo[key]
            assert(a and a.device and not a.reader and a.event==pair[1] and a.title==pair[2],key)
        end
        local compare=actionInfo.go7_compare_progress
        assert(compare.reader and not compare.device and compare.event=="GoSevenCompareProgress")
        assert(not actions.wifi_on and not actions.wifi_off and not actions.toggle_wifi)
        for _,id in ipairs({"on","toggle","off"}) do p["on"..actions["go7_wifi_"..id]](p) end
    elseif m=="no helper" or m=="advance" or m=="conflict" or m=="equal" or m=="write timeout" then
        if m~="equal" then current=11 p.ui.rolling.current_page=11 end
        if m=="conflict" then server=12 end
        p:updateProgress(true,true)
    else
        local getInfo=package.loaded.android.getNetworkInfo
        package.loaded.android.getNetworkInfo=function() return 0,1 end
        p:getProgress(true,true)
        if m=="repeat" then p:getProgress(true,true) p:onGoSevenWifiToggle() end
        if m=="cancel" then p:onCloseDocument() end
        if m=="sleep" then awake=false p:onSuspend() awake=true p:onResume() end
        if m=="moved" then current=11 p.ui.rolling.current_page=11 end
        package.loaded.android.getNetworkInfo=getInfo
    end
    while #tasks>0 do table.remove(tasks,1)() end
    assert(not temporary and radio==(m=="connected") and events==exp,m..": "..events)
    print("ok demand",m)
end
demand("mismatch","")
demand("legacy mismatch","")
demand("wrong push","")
demand("filename","")
demand("nil digest","")
demand("gestures","enable toggle disable ")
demand("connected","pull ")
demand("temporary","start pull finish ")
demand("denied","")
demand("legacy","original ")
demand("no guard","")
demand("offline","start finish ")
demand("repeat","start pull finish ")
demand("cancel","start finish ")
demand("sleep","start finish ")
demand("moved","start finish ")
demand("error","start pull finish ")
demand("equal","start get finish ")
demand("conflict","start get finish ")
demand("advance","start get put get finish ")
demand("write timeout","start get put get finish ")
demand("no helper","")

local function automatic(m, target, expected, trace, opening)
    events,mode,current,server,test,used="",m,10,target,false,false
    active,scheduled,awake,owned,radio=false,false,true,false,m=="wifi on" or m=="existing only"
    tasks,temporary,actions={},false,{}
    local originalRadio=radio
    local stamp=m=="stale" and 3 or 0
    G_reader_settings={
        readSetting=function() return {id=stamp} end,
        saveSetting=function(_,_,v) stamp=v.id end,
    }
    local count,alerts=0,0
    ui.show=function() alerts=alerts+1 end
    ui.scheduleIn=function(_,_,f) table.insert(tasks,f) end
    local jcall=j.callObjectMethod
    local enabled=m~="opt out"
    function j:callObjectMethod(obj,name,sig,...)
        local _,op=...
        if op=="auto_pull" then return {ok=enabled} end
        if op=="changing" then
            count=count+1
            return {ok=m=="transition" and count<=3}
        end
        if op=="demand" then return {ok=m~="existing only" and m~="demand off"} end
        if op=="temporary" then return {ok=temporary} end
        return jcall(self,obj,name,sig,...)
    end
    local p={path="mock",onReaderReady=function() end,settings={username="m",userkey="m",
        custom_server="https://sync.crosspointreader.com"},ui={document=d,rolling={current_page=10,xpointer="10"}},
        device_id=m=="own" and "mock" or "reader",getDocumentDigest=function() return "id" end,
        getLastProgress=function() return pointer(current) end,getLastPercent=function() return current/100 end,
        getProgress=function() error("automatic pull must be silent") end,
        updateProgress=function() error("unexpected push") end,
        syncToProgress=function(self,xp)
            current=m=="rollback" and xp~="10" and 1 or number(xp)
            self.ui.rolling.xpointer=pointer(current)
            self.ui.rolling.current_page=math.floor(current)
            self:onPageUpdate(math.floor(current))
        end}
    if opening=="wake" or opening=="resume" then enabled=false end
    register(p)
    p:onReaderReady()
    if opening=="wake" or opening=="resume" then
        awake=opening=="resume"
        p:onSuspend()
        enabled=true
        awake=true
        p:onResume()
    end
    if m=="race" or m=="toggle off" or m=="close" or m=="round trip" or m=="switch book" then
        table.remove(tasks,1)()
        if m=="race" then current=11 p.ui.rolling.current_page=11
        elseif m=="round trip" then p:onPageUpdate(11) p:onPageUpdate(10)
        elseif m=="toggle off" then enabled=false
        elseif m=="switch book" then p.ui.document={}
        else p:onCloseDocument() end
    end
    local ticks=0
    while #tasks>0 do
        ticks=ticks+1 assert(ticks<160)
        table.remove(tasks,1)()
    end
    j.callObjectMethod=jcall
    assert(alerts==0 and not temporary and radio==originalRadio, m.." network or UI")
    assert(current==expected and events==trace, m.." page "..current.." trace "..events)
    if m=="transition" then assert(count>=4) end
    if m=="hang" then assert(collected) end
    print("ok auto",m)
end
local temporaryGet="start get finish "
automatic("opt out",12,10,"")
automatic("block",12,10,temporaryGet)
automatic("bad address",12,10,temporaryGet)
automatic("heading",12,12,temporaryGet)
automatic("open",12,12,temporaryGet)
automatic("wake",12,12,temporaryGet,"wake")
automatic("resume",12,10,"","resume")
automatic("within",10.2,10.2,temporaryGet)
automatic("equal",10,10,temporaryGet)
automatic("earlier",9,10,temporaryGet)
automatic("own",12,10,temporaryGet)
automatic("stale",12,10,temporaryGet)
automatic("mismatch",12,10,"")
automatic("replaced",12,10,temporaryGet)
automatic("wrong",12,10,temporaryGet)
automatic("rollback",12,10,temporaryGet)
automatic("transition",12,12,temporaryGet)
automatic("offline",12,10,"start finish ")
automatic("GET failed",12,10,temporaryGet)
automatic("read timeout",12,10,"start get get finish ")
automatic("temporary timeout",12,12,"start get get finish ")
automatic("fork error",12,10,"start finish ")
automatic("hang",12,10,temporaryGet)
automatic("denied",12,10,"")
automatic("wifi on",12,12,"get ")
automatic("existing only",12,12,"get ")
automatic("demand off",12,10,"")
automatic("race",12,11,temporaryGet)
automatic("round trip",12,10,temporaryGet)
automatic("toggle off",12,10,temporaryGet)
automatic("close",12,10,temporaryGet)
automatic("switch book",12,10,temporaryGet)

-- Drive the actual suspend/resume hooks with an initially disabled adapter.
-- Enabling the adapter and joining a network are deliberately separate events.
local function sleepWifi(m, expected)
    events,mode,current,server,test,used="",m,10,10,false,false
    active,scheduled,awake,owned,radio=false,false,true,false,m=="connected"
    tasks,temporary,actions={},false,{}
    local clock, enabled, loan, joined, attempt=0,m~="opt out",false,radio,0
    local alerts=0
    local oldCall,oldInfo,oldTime=j.callObjectMethod,package.loaded.android.getNetworkInfo,package.loaded.socket.gettime
    local held,starts,ends=false,0,0
    local oldShow=ui.show
    G_reader_settings=nil
    package.loaded.socket.gettime=function() return 100+clock end
    package.loaded.android.getNetworkInfo=function() return radio and joined and 1 or 0,1 end
    ui.show=function() alerts=alerts+1 end
    ui.scheduleIn=function(_,delay,f) table.insert(tasks,{delay,f}) end
    function j:callObjectMethod(obj,name,sig,...)
        local _,op=...
        if op=="auto_pull" then return {ok=m=="auto interrupted" and awake and clock==0} end
        if op=="temporary" then return {ok=loan or temporary} end
        if op=="demand" then return {ok=m~="demand off"} end
        if op=="sync_begin" then
            if (not enabled and not radio) or m=="hold denied" then return {ok=false} end
            if awake or held then note("bad acquire") end
            starts=starts+1
            held=true
            return {ok=true}
        end
        if op=="sync_held" then
            return {ok=held and m~="start timeout" and (m~="slow start" or clock>=1)
                and (m~="expired" or not loan) and not (m=="expire before PUT" and events=="borrow get ")}
        end
        if op=="sync_end" then
            if not held or loan then note("bad release") end
            ends=ends+1
            held=false
            return {ok=true}
        end
        if op=="sleep_borrow" then
            if not held or (m=="slow start" and clock<1) then note("radio before lock") end
            attempt=attempt+1
            if not enabled or awake or loan or radio or owned or temporary or m=="denied" then return {ok=false} end
            loan,radio=true,true
            note("borrow")
            return {ok=true}
        end
        if op=="sleep_active" then return {ok=loan and not awake and enabled} end
        if op=="sleep_finish" then
            if loan then
                note("release")
                radio,joined,loan=false,false,false
            end
            return {ok=true}
        end
        if loan and (op=="off" or op=="delay" or op=="finish" or op=="sleeping") then
            note("wrong owner")
            return {ok=false}
        end
        return oldCall(self,obj,name,sig,...)
    end
    local p={path="mock",onReaderReady=function() end,settings={username="m",userkey="m",
        custom_server="https://sync.crosspointreader.com"},ui={document=d,rolling={current_page=10,xpointer="10"}},
        device_id="reader",getDocumentDigest=function() return "id" end,
        getLastProgress=function() return pointer(current) end,getLastPercent=function() return current/100 end,
        getProgress=function() error("unexpected pull") end,updateProgress=function() error("unexpected push") end}
    register(p)
    p:onReaderReady()
    if m=="auto interrupted" then table.remove(tasks,1)[2]() end
    current=m=="backward" and 9 or m=="equal" and 10 or m=="within" and 10.1 or 11
    p.ui.rolling.current_page=math.floor(current)
    if m=="conflict" then server=12 end
    if m=="same page conflict" then server=10.4 end
    awake=m=="app switch"
    p:onSuspend()
    p:onSuspend()
    local ticks=0
    while #tasks>0 do
        ticks=ticks+1 assert(ticks<200)
        local run=table.remove(tasks,1)
        clock=clock+run[1]
        if loan and clock>=1.5 and m~="offline" then joined=true end
        if loan and m=="disable during connect" then enabled=false end
        if loan and m=="early wake" and not awake then awake=true p:onResume() end
        if loan and m=="close" then p:onCloseDocument() end
        if loan and m=="timeout jump" then clock=17 end
        if events=="borrow get " then
            if m=="disabled after GET" then enabled=false end
            if m=="moved" then current=12 p.ui.rolling.current_page=12 end
            if m=="dropped" then joined=false end
            if m=="resume before PUT" and not awake then awake=true p:onResume() end
        end
        run[2]()
    end
    local wanted=m~="opt out" and m~="app switch" and m~="backward" and m~="hold denied"
    assert(not held and ends==starts and starts==(wanted and 1 or 0),m.." CPU hold mismatch")
    if m=="offline" then assert(clock>=15 and clock<15.5) end
    if m~="close" then
        awake=true
        p:onResume()
        while #tasks>0 do table.remove(tasks,1)[2]() end
    end
    assert(attempt<=1 and not loan and not temporary and not scheduled and not owned and alerts==0,m.." leaked state")
    assert(radio==(m=="connected") and events==expected,m.." got "..events)
    j.callObjectMethod,package.loaded.android.getNetworkInfo,package.loaded.socket.gettime=oldCall,oldInfo,oldTime
    ui.show=oldShow
    print("ok sleep wifi",m)
end

local sent="borrow get put get release "
local skipped="borrow get release "
sleepWifi("forward",sent)
sleepWifi("within",sent)
sleepWifi("demand off",sent)
sleepWifi("opt out","")
sleepWifi("connected","get put get off on ")
sleepWifi("denied","")
sleepWifi("equal",skipped)
sleepWifi("backward","")
sleepWifi("conflict",skipped)
sleepWifi("same page conflict",skipped)
sleepWifi("wrong",skipped)
sleepWifi("replaced",skipped)
sleepWifi("offline","borrow release ")
sleepWifi("timeout jump","borrow release ")
sleepWifi("GET failed",skipped)
sleepWifi("read timeout","borrow get get release ")
sleepWifi("write timeout",sent)
sleepWifi("bad id",sent)
sleepWifi("bad",sent)
sleepWifi("wake PUT","borrow get put release ")
sleepWifi("wake GET",skipped)
sleepWifi("fork error","borrow release ")
sleepWifi("hang",skipped)
sleepWifi("app switch","")
sleepWifi("early wake","borrow release ")
sleepWifi("disable during connect","borrow release ")
sleepWifi("close","borrow release ")
sleepWifi("disabled after GET",skipped)
sleepWifi("moved",skipped)
sleepWifi("dropped",skipped)
sleepWifi("resume before PUT",skipped)
sleepWifi("auto interrupted","start finish "..sent)
sleepWifi("hold denied","")
sleepWifi("expired","borrow release ")
sleepWifi("expire before PUT",skipped)
sleepWifi("start timeout","")
sleepWifi("slow start",sent)

-- Compare is read-only until the user chooses, even with a newer server row.
local function comparison(m, initial, action, result, wantPage, wantServer)
    events,mode,current,server,test,used="",m,10,initial,false,false
    active,scheduled,awake,owned,radio=false,false,true,false,m=="connected"
    tasks,temporary,actions={},false,{}
    tickUs=100000000
    local waitShown=false
    local dialog,stamp,writes,last,reads=nil,100,0,"",0
    local source="go 7"
    if m=="other reader" then source="Metalio" end
    local oldGet,oldPut=client.get_progress,client.update_progress
    local prevShow,prevClose=ui.show,ui.close
    ui.scheduleIn=function(_,_,f) table.insert(tasks,f) end
    ui.show=function(_,w)
        if w.text=="Проверяю выбранную позицию…" then waitShown=true end
        if w.buttons then dialog=w elseif w.timeout then last=w.text end
    end
    ui.close=function(_,w)
        if w==dialog then dialog=nil end
        if w.dismiss_callback then w.dismiss_callback() end
    end
    assert(loadfile("tests/progress_menu.lua") or loadfile("progress_menu.lua"))()
    local explicit=false
    package.loaded.Spore={new_from_lua=function(spec)
        assert(spec.methods.update_progress.path=="/api/v1/progress")
        explicit=true
        return raw
    end}
    function client:get_progress(u,k,id,cb)
        note("get")
        reads=reads+1
        if m=="no response" then return cb(false,{}) end
        if not server then return cb(true,{}) end
        cb(true,{document=id,progress=(m=="block changed" and reads==2 and block.."/text().998" or wire(server)),percentage=server/100,
            timestamp=stamp,device_id=m=="other reader" and "reader" or "mock",
            device=m=="missing source" and "" or m=="long source" and string.rep("x",130)
                or source})
    end
    function client:update_progress(u,k,id,meta,xp,pct,name,device,cb)
        assert(explicit and not meta and xp=="10")
        writes=writes+1
        note("put")
        if m~="ignored" then server=tonumber(xp) stamp=stamp+1 end
        if m=="no ack" then return cb(false) end
        cb(true,200,{document=id,timestamp=stamp})
    end
    local p={path="mock",onReaderReady=function() end,settings={username="m",userkey="m",
        custom_server="https://sync.crosspointreader.com"},ui={document=d,rolling={current_page=10,xpointer="10"}},
        device_id="mock",getDocumentDigest=function() return "id" end,
        getLastProgress=function() return pointer(current) end,getLastPercent=function() return current/100 end,
        getProgress=function() error("unexpected pull") end,updateProgress=function() error("unexpected push") end,
        syncToProgress=function(self,xp)
            current=(m=="rollback" and xp~="10") and 1 or number(xp)
            self.ui.rolling.current_page=math.floor(current)
            self.ui.rolling.xpointer=pointer(current)
            self:onPageUpdate(math.floor(current))
        end}
    p.ui.toc={getTocTitleByPage=function(_,xp)
        if m=="missing toc" then error("no TOC") end
        if m=="page fallback" and type(xp)=="string" then return "" end
        return number(xp) > 10 and "Second\nchapter" or "First"
    end}
    local function drain()
        local ticks=0
        while #tasks>0 do
            ticks=ticks+1 assert(ticks<180)
            table.remove(tasks,1)()
        end
    end
    register(p)
    p:onReaderReady()
    assert(p["on"..actions.go7_compare_progress](p))
    drain()
    assert(writes==0 and current==10)
    if action and initial~=10 and m~="connected" then
        assert(temporary and radio,m.." should hold Wi-Fi until selection")
    else
        assert(not temporary)
    end
    if action then
        assert(dialog and dialog.body,m.." dialog missing")
        local labels, advanced = {}, nil
        for _,w in ipairs(dialog.labels) do
            if w.text then
                labels[#labels+1]=w.text
                assert(w.max_width<=900)
                if w.bold and w.text:find("Страница") then advanced=w.text end
            end
        end
        local text=table.concat(labels,"|")
        assert(text:find("Локальный прогресс") and text:find("BOOX Go 7"))
        if initial then
            assert(text:find("Удалённый прогресс") < text:find("Локальный прогресс"))
            assert(text:find(os.date("%H:%M",100),1,true))
        end
        assert(#dialog.buttons==1 and #dialog.buttons[1]==1)
        if initial==10 then
            assert(#dialog.cards==0 and not advanced and dialog.buttons[1][1].text=="Закрыть")
        elseif not initial then
            assert(#dialog.cards==1 and not text:find("Удалённый прогресс"))
            assert(text:find("На CrossPoint"))
        else
            assert(dialog.title=="Сравнить прогресс" and #dialog.cards==2)
            if m=="block" or m=="block changed" then
                assert(text:find("Открыть начало блока на стр. 12"))
                assert(text:find("Точное смещение недоступно"))
            elseif m=="first" then
                assert(text:find("Открыть страницу 1"))
            else
                assert(text:find("На BOOX"))
            end
            assert(text:find("На CrossPoint"))
            assert(dialog.buttons[1][1].text=="Отмена")
            assert(advanced:find("Страница "..math.floor(math.max(initial,10)).." из 100"))
            if m~="missing toc" and initial>10 then
                assert(text:find("Second chapter")<text:find("First"))
            end
        end
        if initial==10.2 then
            assert(text:find("разные места") and advanced:find("дальше"))
            local _,count=text:gsub("Страница 10 из 100  ·  10,00%%","")
            assert(count==2,"two offsets on one page must share its display percentage")
        end
        if m=="remote changed" then server=15 end
        if m=="new stamp" then stamp=101 end
        if m=="new stamp" or m=="block changed" or m=="boundary" then tickUs=tickUs+30000000 end
        if m=="just fresh" then tickUs=tickUs+29999999 end
        if m=="clock reversed" then tickUs=tickUs-1 end
        if m=="missing clock" then tickUs=nil end
        if m=="shown snapshot" then server=15 end
        if m=="changed source" then source="Other" end
        if m=="other reader" then assert(text:find("Metalio",1,true)) end
        if m=="long source" or m=="missing source" then assert(text:find("BOOX Go 7  ·",1,true)) end
        if m=="moved" then current=11 p.ui.rolling.current_page=11 end
        if m=="expired" or m=="expired cancel" then
            assert(temporary)
            temporary,radio=false,false
            note("expire")
        end
        local tap=dialog:action(action)
        if m=="suspend" then awake=false p:onSuspend() awake=true p:onResume() end
        if m=="closed" then p:onCloseDocument() end
        tap()
        tap()
        if m=="just fresh" or m=="shown snapshot" then
            assert(current==12 and not waitShown and reads==1 and not temporary)
        elseif m=="boundary" or m=="local ahead" then
            assert(waitShown and current==10)
        end
        drain()
    end
    assert(not dialog and not temporary and radio==(m=="connected"))
    assert(current==wantPage and server==wantServer and writes<=1,m.." position")
    assert(events==result,m.." got "..events.." last "..last)
    if m=="ignored" or m=="no ack" then assert(last:find("не подтверждена")) end
    client.get_progress,client.update_progress=oldGet,oldPut
    ui.show,ui.close=prevShow,prevClose
    print("ok compare",m)
end
local seen="start get finish "
local checked="start get get finish "
local upload="start get get put get finish "
comparison("equal",10,1,seen,10,10)
comparison("dismiss",12,3,seen,10,12)
comparison("pull back",8,1,seen,8,8)
comparison("pull forward",14,1,seen,14,14)
comparison("same page",10.2,1,seen,10.2,10.2)
comparison("rollback",12,1,seen,10,12)
comparison("local ahead",8,2,upload,10,10)
comparison("local behind",12,2,upload,10,10)
comparison("empty",nil,1,upload,10,10)
comparison("connected",12,2,"get get put get ",10,10)
comparison("remote changed",12,2,checked,10,15)
comparison("new stamp",12,1,checked,10,12)
comparison("moved",12,2,seen,11,12)
comparison("suspend",12,2,seen,10,12)
comparison("closed",12,1,seen,10,12)
comparison("no response",12,nil,seen,10,12)
comparison("mismatch",12,nil,"",10,12)
comparison("ignored",12,2,upload,10,12)
comparison("no ack",12,2,"start get get put finish ",10,10)
comparison("missing toc",12,3,seen,10,12)
comparison("page fallback",12,3,seen,10,12)
comparison("missing source",12,3,seen,10,12)
comparison("long source",12,3,seen,10,12)
comparison("changed source",12,2,checked,10,12)
comparison("other reader",12,1,seen,12,12)
comparison("block",12,1,seen,12,12)
comparison("block changed",12,1,checked,10,12)
comparison("heading",12,1,seen,12,12)
comparison("bad address",12,nil,seen,10,12)
comparison("first",1,1,seen,1,1)
comparison("expired",12,2,"start get expire start get put get finish ",10,10)
comparison("expired cancel",12,3,"start get expire ",10,12)
comparison("just fresh",12,1,seen,12,12)
comparison("boundary",12,1,checked,12,12)
comparison("shown snapshot",12,1,seen,12,15)
comparison("clock reversed",12,1,checked,12,12)
comparison("missing clock",12,1,checked,12,12)
