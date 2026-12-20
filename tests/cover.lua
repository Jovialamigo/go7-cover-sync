-- Test the production Lua script with mock JNI, network, KOReader and server.
local active,scheduled,register,events,mode,current,server,test,used,awake,owned,radio
package.loaded.userpatch={registerPatchPluginFunc=function(name,f) register=f end}
package.loaded.device={model="Go7"}
package.loaded.socket={gettime=function() return 100 end}
package.loaded.datastorage={getPatchesDir=function() return "mock" end}
package.loaded["ui/uimanager"]={nextTick=function(_,f) f() end,scheduleIn=function(_,_,f) f() end}
local tasks,temporary,actions
package.loaded.dispatcher={registerAction=function(_,key,a) actions[key]=a.event end}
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
    if op=="demand" then return {ok=mode~="legacy"} end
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
    if op=="ready" then return {ok=awake and ready} end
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
local d={file="mock.epub",getCurrentPage=function() return math.floor(current) end,
    isXPointerInDocument=function(_,xp) return tonumber(xp)~=nil end,
    getPageCount=function() return 100 end,
    compareXPointers=function(_,a,b) return tonumber(a)<tonumber(b) and 1 or -1 end,
    getPageFromXPointer=function(_,xp) return math.floor(tonumber(xp)) end}
local net={block_timeout=2,total_timeout=5}
function net:set_timeout(b,t) self.block_timeout,self.total_timeout=b,t end
package.loaded.socketutil=net
local raw={}
function raw:reset_middlewares() assert(self==raw) end
function raw:enable(name) assert(self==raw and name=="GinClient") end
function raw:get_progress(payload)
    assert(self==raw and payload=="id" and net.block_timeout==6 and net.total_timeout==9)
    if mode=="read timeout" then error("timeout") end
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
    assert(self.client:get_progress(id)==200)
    if mode=="wake GET" then awake=true end
    cb(mode~="GET failed",{document=mode=="wrong" and "other" or id,progress=tostring(server),percentage=server/100,timestamp=2,device_id="mock"})
end
function client:update_progress(u,k,id,meta,xp,pct,name,device,cb)
    note("put")
    assert(self.client:update_progress(id)==200)
    assert(meta==nil and xp==tostring(current))
    if mode=="wake PUT" then awake=true end
    cb(true,mode=="bad" and 202 or 200,{document=mode=="bad id" and "other" or id,timestamp=2})
end
package.loaded.KOSyncClient={new=function() return setmetatable({client=raw},{__index=client}) end}
dofile("2-go7-cover-sync.lua")
io.open=function(path)
    if path=="mock/go7-cover.test" and test and not used or path=="mock/go7-cover.test.used" and used then return {close=function() end} end
end
os.rename=function() used=true return true end
local function run(m,localPage,remote,expected,testing)
    events,mode,current,server,test,used="",m,10,10,testing,false
    active,scheduled=false,false
    awake,owned,radio=true,false,true
    local p={path="mock",onReaderReady=function() end,settings={auto_sync=m=="auto",username="mock",userkey="mock",
        custom_server="https://sync.crosspointreader.com"},ui={document=d,rolling={current_page=10}},
        device_id="mock",getDocumentDigest=function() return "id" end,
        getLastProgress=function() return tostring(current) end,getLastPercent=function() return current/100 end,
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
run("forward",15,10,"get put off on ")
run("within page",10.2,10,"get put off on ")
run("manual",14,12,"get put off on ")
run("ahead",15,16,"get delay ")
run("conflict",15,11,"get delay ")
run("unchanged",10,10,"get off on ")
run("already synced",15,15,"get off on ")
run("rewind",8,10,"delay ")
run("bad",13,10,"get put delay ")
run("bad id",13,10,"get put delay ")
run("wrong",13,10,"get delay ")
run("GET failed",13,10,"get delay ")
run("awake",13,10,"")
run("wake GET",13,10,"get ")
run("wake PUT",13,10,"get put ")
run("offline",13,10,"delay ")
run("auto",13,10,"")
run("disabled",13,10,"")
run("no helper",13,10,"")
run("refusal",13,10,"get put off delay ")
run("test match",10,10,"get get put off on get delay ",true)
run("test moved",12,10,"get delay delay ",true)
run("test remote moved",10,12,"get get delay delay ",true)
run("test same page other offset",10,10.1,"get get delay delay ",true)
run("read timeout",15,10,"get delay ")
run("write timeout",15,10,"get put delay ")

local function demand(m, exp)
    events,mode,current,server,test,used="",m,10,10,false,false
    active,scheduled,awake,owned,radio=false,false,true,false,m=="connected"
    tasks,temporary,actions={},false,{}
    local ui=package.loaded["ui/uimanager"]
    ui.scheduleIn=function(_,_,f) table.insert(tasks,f) end
    local p={path="mock",onReaderReady=function() end,settings={username="m",userkey="m",
        custom_server="https://sync.crosspointreader.com"},ui={document=d,rolling={current_page=10}},
        device_id="mock",getDocumentDigest=function() return "id" end,
        getLastProgress=function() return tostring(current) end,getLastPercent=function() return current/100 end,
        _epub_pull_guard=m~="no guard",getProgress=function(_,ensure,interactive)
            if m=="legacy" then assert(ensure) note("original") return end
            assert(not ensure and interactive)
            note("pull")
            if m=="error" then error("network") end
        end,updateProgress=function() error("unguarded push") end}
    register(p)
    p:onReaderReady()
    if m=="gestures" then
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
demand("advance","start get put finish ")
demand("write timeout","start get put finish ")
demand("no helper","")
