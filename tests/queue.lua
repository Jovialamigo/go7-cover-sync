-- Isolated KOReader, Android radio, JSON store and child worker. A restart
-- reloads the actual user patch with only the in-memory "disk" preserved.
local files, blobs, tasks, register, server, flags, puts, gets
local awake, radio, temporary, otherFile, dialog, alerts
local path = "settings/go7-close-queue.json"
local function copy(t)
    if type(t)~="table" then return t end
    local c={}
    for k,v in pairs(t) do c[k]=copy(v) end
    return c
end
package.loaded.json={
    encode=function(t) blobs[#blobs+1]=copy(t) return tostring(#blobs) end,
    decode=function(b) return copy(assert(blobs[tonumber(b)])) end,
}
local function rows()
    if not files[path] then return {} end
    return package.loaded.json.decode(files[path]).entries
end
local function row(id) return rows()["scope:"..(id or "A")] end
local function empty() return not next(rows()) end
local function openFile(name,m)
    if name:match("%.sdr$") then
        local id=name:sub(1,1)
        return {lines=function()
            return function() return '    ["last_xpointer"] = "'..(flags.saved or row(id).xp)..'",' end
        end,close=function() end}
    end
    if name==path and files[name] then
        return {read=function() return files[name] end,close=function() return true end}
    elseif name==path..".tmp" and m=="wb" then
        return {write=function(_,s) files[name]=s return true end,
            flush=function() return true end,close=function() return true end}
    end
    return nil,"missing",2
end
io.open=openFile
os.rename=function(a,b)
    if flags.disk then return nil end
    files[b],files[a]=files[a],nil
    return true
end
local function tick()
    local fn=table.remove(tasks,1)
    if fn then fn() end
end
local function drain()
    for _=1,300 do if #tasks==0 then return end; tick() end
    error("unbounded retries")
end
package.loaded["ui/uimanager"]={nextTick=function(_,f) f() end,
    scheduleIn=function(_,seconds,f) assert(type(seconds)=="number");tasks[#tasks+1]=f end,show=function() end}
package.loaded["ui/uimanager"].getElapsedTimeSinceBoot=function() return 1 end
package.loaded["ui/widget/infomessage"]={new=function(_,t) return t end}
package.loaded.userpatch={registerPatchPluginFunc=function(_,fn) register=fn end}
package.loaded.docsettings={findSidecarFile=function(_,file) return file..".sdr" end}
package.loaded.util={partialMD5=function(file)
    flags.hashes=(flags.hashes or 0)+1
    return otherFile or file:match("^(.*)%.epub$")
end}
package.loaded["ffi/sha2"]={md5=function(s) return s:match("^user%z") and "scope" or s end}
package.loaded.datastorage={getPatchesDir=function() return "mock" end,getSettingsDir=function() return "settings" end}
package.loaded.device={model="go7"}
package.loaded.socket={gettime=function() return 100 end}
package.loaded["ui/time"]={
    boottime_or_monotonic=function() return flags.tickUs or 100000000 end,
    s=function(seconds) return seconds*1000000 end,
}
package.loaded.dispatcher={registerAction=function() end}
local j={env={[0]={NewStringUTF=function(_,s) return s end,ExceptionCheck=function() return 0 end}}}
function j:callObjectMethod(_,method,_,name,op)
    if method~="call" then return {} end
    if op=="auto_pull" or op=="demand" or op=="close_push" then
        flags.checks=(flags.checks or 0)+1
    end
    if op=="sync_begin" then flags.starts=(flags.starts or 0)+1 end
    -- WifiProvider.enter closes a previous temporary connection.
    if op=="enter" and temporary then
        flags.interrupted=true
        temporary,radio=false,false
    end
    if op=="off" and flags.off and radio and not awake then radio=false end
    if op=="borrow" then
        assert(not temporary,"duplicate borrow")
        flags.borrows=(flags.borrows or 0)+1
        temporary=not radio;radio=true
    end
    if op=="finish" and temporary then
        flags.releases=(flags.releases or 0)+1
        temporary=false;radio=false
    end
    if op=="temporary" then return {ok=temporary} end
    if op=="sleeping" then return {ok=not awake and radio} end
    if op=="ready" then return {ok=awake and radio} end
    return {ok=flags[op]}
end
function j:callBooleanMethod(o,m)
    if m=="isInteractive" then return awake end
    return o.ok
end
package.loaded.android={jni={context=function(_,_,fn) return fn(j) end},app={activity={sdkVersion=33}},
    getNetworkInfo=function() return (radio and not flags.offline) and "1" or "0","1" end}
local pipe
package.loaded["ffi/util"]={fsyncOpenedFile=function() return true end,
    runInSubProcess=function(f) f(1,2) return 1,3 end,
    writeToFD=function(_,s) pipe=s end,readAllFromFD=function() return pipe end,
    isSubProcessDone=function()
        if (flags.latency or 0)<=0 then return true end
        flags.latency=flags.latency-1
        return false
    end}
package.loaded.socketutil={}
local client={}
function client:get_progress(u,k,id,cb)
    gets=gets+1
    if flags.fail or not server[id] then return cb(false) end
    cb(true,{document=id,progress=server[id],percentage=flags.remotePct or (tonumber(server[id]) or 1)/100,timestamp=flags.stamp or 31,device_id=flags.source or "reader",device=flags.label})
end
function client:update_progress(u,k,id,meta,xp,pct,name,device,cb)
    if flags.explicit then
        flags.source,flags.label,flags.stamp=device,name,31
    end
    puts[#puts+1]=id..xp
    if not flags.ignore then server[id]=xp end
    cb(not flags.lost,200,{document=id,timestamp=31})
end
package.loaded.KOSyncClient={new=function() return setmetatable({client={}},{__index=client}) end}
local function restart()
    tasks={}
    dofile("2-go7-cover-sync.lua")
end
local function book(id,page,user)
    local pages=flags.pages or 100
    local d={file=id..".epub",info={},getCurrentPage=function() return page end,
        getPageCount=function() return pages end,isXPointerInDocument=function(_,xp) return tonumber(xp)~=nil end,
        getPageFromXPointer=function(_,xp) return tonumber(xp) end,
        compareXPointers=function(_,a,b) return tonumber(a)<tonumber(b) and 1 or -1 end}
    local p={path="mock",device_id="reader",onReaderReady=function() end,
        settings={username=user or "user",userkey="secret",custom_server="https://sync.crosspointreader.com"},
        ui={document=d,rolling={current_page=page,xpointer=tostring(page)}},
        getDocumentDigest=function() return id end,getLastProgress=function() return tostring(page) end,
        getLastPercent=function() return page/pages end,getProgress=function() end,updateProgress=function() end,
        syncToProgress=function(self,xp)
            assert(flags.navigate,"unexpected move")
            self:turn(tonumber(xp))
        end}
    register(p)
    p:onReaderReady()
    function p:turn(n)
        page=n
        self.ui.rolling.current_page=n
        self.ui.rolling.xpointer=tostring(n)
        self:onPageUpdate(n)
    end
    function p:close(n)
        if n then self:turn(n) end
        self:onCloseDocument()
        self.ui.document=nil
    end
    return p
end
local function test(name,fn)
    files,blobs,puts,gets={}, {},{},0
    server,flags={A="10",B="30"},{enter=true,demand=true,close_push=true,borrow=true,finish=true}
    awake,radio,temporary,otherFile=true,false,false,nil
    dialog,alerts=nil,{}
    local settings={}
    G_reader_settings={readSetting=function(_,k,d) return settings[k] or d end,
        saveSetting=function(_,k,v) settings[k]=v end}
    restart()
    fn()
    assert(not temporary,"radio leak")
    print("ok queue",name)
end
test("disabled",function()
    flags.close_push=false;book("A",10):close(11);drain()
    assert(empty() and gets==0)
end)
test("unchanged",function() book("A",10):close();drain();assert(empty() and gets==0) end)
test("rewind",function() book("A",10):close(9);drain();assert(empty() and gets==0) end)
test("offline and restart in next book",function()
    flags.offline=true;book("A",10):close(12);drain()
    assert(row().base=="10" and row().xp=="12" and gets==0 and not radio)
    assert(not row().username and not row().userkey and not row().doc)
    restart();flags.offline=false;book("B",30);drain()
    assert(empty() and server.A=="12" and server.B=="30" and gets==2 and #puts==1 and not radio)
end)
test("switch and rapid close of two books",function()
    book("A",10):close(11);book("B",30):close(31)
    assert(row() and row("B"));drain()
    assert(empty() and server.A=="11" and server.B=="31" and #puts==2)
end)
test("one entry with original base",function()
    flags.demand=false;book("A",10):close(12);drain()
    restart();local p=book("A",12);p:close(14);drain()
    assert(row().base=="10" and row().xp=="14")
    radio=true;book("A",14);drain()
    assert(empty() and server.A=="14" and radio)
end)
test("paused until reenabled",function()
    book("A",10):close(12);flags.close_push=false;drain()
    assert(row() and gets==0);restart();book("B",30);drain();assert(row() and gets==0)
    flags.close_push=true;book("B",30);drain();assert(empty() and server.A=="12")
end)
test("different account",function()
    book("A",10):close(12);restart();book("B",30,"other");drain()
    assert(row() and gets==0 and #puts==0)
end)
test("server conflict",function()
    book("A",10):close(12);server.A="11";drain()
    assert(row().conflict and #puts==0);restart();book("A",12);drain();assert(gets==1)
end)
test("identity mismatch before PUT",function()
    book("A",10):close(12);tick();otherFile="B";drain()
    assert(row() and #puts==0 and gets==1)
end)
test("ACK but ignored",function()
    flags.ignore=true;book("A",10):close(12);drain()
    assert(row() and #puts==1 and gets==2)
end)
test("lost ACK but verified",function()
    flags.lost=true;book("A",10):close(12);drain()
    assert(empty() and #puts==1 and gets==2)
end)
test("prior PUT already stored",function()
    server.A="12";book("A",10):close(12);drain();assert(empty() and #puts==0)
end)
test("sleep during network",function()
    book("A",10):close(12);tick();awake=false;drain()
    assert(row() and #puts==0 and not radio)
end)
test("failed replacement preserves disk",function()
    flags.demand=false;book("A",10):close(12);drain()
    flags.disk=true;book("A",12):close(13);drain();assert(row().xp=="12")
end)
test("cancellation on rewind to base",function()
    flags.demand=false;book("A",10):close(12);drain()
    book("A",12):close(10);drain();assert(empty() and #puts==0)
end)

test("changed sidecar prevents stale retry",function()
    flags.saved="13";book("A",10):close(12);drain()
    assert(row() and gets==1 and #puts==0)
end)
test("multiple requests share an already enabled adapter",function()
    radio=true;book("A",10):close(11);drain()
    assert(server.A=="11" and #puts==1 and radio and empty())
end)
test("disabled during read",function()
    book("A",10):close(12);tick();flags.close_push=false;drain()
    assert(row() and not radio and #puts==0)
end)
test("restart before the first network tick",function()
    book("A",10):close(11);assert(row() and gets==0);restart()
    book("B",30);drain();assert(#puts==1 and empty() and server.A=="11")
end)
test("second book independent of a conflict",function()
    book("A",10):close(11);book("B",30):close(31);server.A="15";drain()
    assert(row().conflict and not row("B") and server.B=="31" and server.A=="15")
end)
test("newer manual choice wins",function()
    book("A",10):close(12);restart();server.A="12";book("A",12);drain()
    assert(empty() and gets==1 and #puts==0)
end)

test("turning immediately in B resumes pending A",function()
    flags.auto_pull=true
    book("A",10):close(12)
    local b=book("B",30)
    b:turn(31);drain()
    assert(empty() and server.A=="12" and server.B=="30" and #puts==1 and not radio)
end)
test("turn in B while its GET is pending",function()
    flags.auto_pull=true
    book("A",10):close(12)
    local b=book("B",30)
    for _=1,8 do if gets>0 then break end;tick() end
    assert(gets==1 and radio)
    b:turn(31);drain()
    assert(empty() and server.A=="12" and server.B=="30" and #puts==1 and not radio)
end)
local function interrupted()
    radio=true
    book("A",10):close(12)
    tick();tick();tick()
    assert(server.A=="12" and #puts==1 and row())
    restart()
end
test("continue after interruption between PUT and verification",function()
    interrupted()
    book("A",12):close(14);drain()
    assert(empty() and server.A=="14" and #puts==2)
end)
test("intermediate address from another device stays protected",function()
    interrupted()
    flags.source="another"
    book("A",12):close(14);drain()
    assert(row().conflict and server.A=="12" and #puts==1)
end)
test("interrupted upload cannot authorize rewind",function()
    interrupted()
    book("A",12):close(11);drain()
    assert(row().conflict and server.A=="12" and #puts==1)
end)
test("unsent intermediate address cannot authorize upload",function()
    book("A",10):close(12);restart()
    server.A="12";book("A",12):close(14);drain()
    assert(row().conflict and #puts==0)
end)
test("unreadable queue blocks automatic pull",function()
    files[path]="broken"
    flags.auto_pull=true;flags.source="another";flags.navigate=true;server.A="14"
    local a=book("A",12);drain()
    assert(a:getLastProgress()=="12" and gets==0 and files[path]=="broken")
end)
test("manual conflict resolution followed by immediate turn",function()
    book("A",10):close(12);server.A="15";drain()
    assert(row().conflict)
    local a=book("A",12)
    flags.source="another";flags.navigate=true
    a:getProgress(false,true)
    assert(a:getLastProgress()=="15")
    a:close(16);drain()
    assert(empty() and server.A=="16" and #puts==1)
end)
test("pause after preflight before write",function()
    book("A",10):close(12);tick();tick();flags.close_push=false;drain()
    assert(row() and gets==1 and #puts==0 and not radio)
end)
test("pause after write and resume without duplicate",function()
    interrupted()
    flags.close_push=false;book("A",12);drain()
    assert(row() and #puts==1)
    flags.close_push=true;book("B",30);drain()
    assert(empty() and #puts==1)
end)
test("suspend in B while queue is using already enabled Wi-Fi",function()
    radio=true;flags.sync_begin=true;flags.sync_held=true
    book("A",10):close(12)
    local b=book("B",30)
    b:turn(31)
    for _=1,8 do if gets>0 then break end;tick() end
    assert(gets==1 and radio and not temporary)
    awake=false;b:onSuspend();drain()
    assert(server.B=="31" and server.A=="10" and row() and #puts==1)
    awake=true;b:onResume();drain()
    assert(server.A=="12" and empty() and #puts==2)
end)
test("sleep completes pending upload and verifies newer position",function()
    radio=true;flags.sync_begin=true;flags.sync_held=true
    book("A",10):close(12);restart()
    local a=book("A",12)
    a:turn(13);awake=false;a:onSuspend();drain()
    assert(server.A=="13" and empty() and #puts==1 and gets==2)
end)
test("sleep cannot replace changed remote position",function()
    radio=true;flags.sync_begin=true;flags.sync_held=true
    book("A",10):close(12);restart()
    server.A="15";local a=book("A",12)
    a:turn(13);awake=false;a:onSuspend();drain()
    assert(server.A=="15" and row() and #puts==0)
end)
test("preflight cannot authorize write if disk fails",function()
    book("A",10):close(12);tick();tick();flags.disk=true;drain()
    assert(row() and gets==1 and #puts==0 and not radio)
end)
test("changed account cancels after preflight",function()
    local a=book("A",10)
    a:close(12);tick();tick();a.settings.username="other";drain()
    assert(row() and gets==1 and #puts==0 and not radio)
end)
test("restart at each network boundary without duplicate writes",function()
    radio=true
    for stage=0,6 do
        server.A="10";puts={}
        book("A",10):close(12)
        for _=1,stage do tick() end
        restart();book("B",30);drain()
        assert(empty() and server.A=="12" and #puts==1 and radio,stage)
    end
end)
test("network loss at each boundary, more reading, then reconnect",function()
    for stage=0,6 do
        server.A="10";puts={}
        book("A",10):close(12)
        for _=1,stage do tick() end
        flags.offline=true;drain()
        book("A",12):close(14);drain()
        assert(not radio and row().xp=="14",stage)
        flags.offline=false;restart();book("B",30);drain()
        assert(empty() and server.A=="14" and puts[#puts]=="A14" and not radio,stage)
    end
end)
test("position changes on other device before verification",function()
    interrupted();server.A="19"
    book("A",12):close(14);drain()
    assert(row().conflict and server.A=="19" and #puts==1)
end)
test("pending local change prevents auto pull even when paused",function()
    book("A",10):close(12);restart()
    flags.close_push=false;flags.auto_pull=true;flags.source="other";flags.navigate=true
    server.A="15";local a=book("A",12);drain()
    assert(a:getLastProgress()=="12" and row().xp=="12" and gets==0)
end)
test("invalid row does not disable processing a different book",function()
    book("A",10):close(12);restart()
    local q=package.loaded.json.decode(files[path])
    q.entries["scope:A"].base=false
    files[path]=package.loaded.json.encode(q)
    flags.auto_pull=true;flags.source="other";flags.navigate=true
    server.A="15";local a=book("A",12);drain()
    assert(a:getLastProgress()=="12" and gets==0)
    a:close();book("B",30):close(32);drain()
    assert(server.A=="15" and server.B=="32" and #puts==1 and row().base==false)
end)
test("account changed while reading must not inherit the original session",function()
    local a=book("A",10)
    a.settings.username="other";a:close(12);drain()
    assert(empty() and #puts==0 and gets==0)
end)
test("ignored sleep write leaves base intact for close",function()
    radio=true;flags.sync_begin=true;flags.sync_held=true
    local a=book("A",10)
    a:turn(11);flags.ignore=true;awake=false;a:onSuspend();drain()
    assert(server.A=="10" and a.go7_anchor.xp=="10" and #puts==1 and gets==2)
    awake=true;a:onResume();drain()
    flags.ignore=false;a:close();drain()
    assert(server.A=="11" and #puts==2 and empty())
end)
test("sleep lost ACK confirms new target before more reading",function()
    radio=true;flags.sync_begin=true;flags.sync_held=true
    book("A",10):close(12);restart()
    local a=book("A",12)
    a:turn(13);awake=false;flags.lost=true;a:onSuspend();drain()
    assert(empty() and server.A=="13" and a.go7_anchor.xp=="13" and #puts==1)
    awake=true;flags.lost=false;a:onResume();drain();a:close(14);drain()
    assert(server.A=="14" and empty() and #puts==2)
end)
test("manual push requires readback before advancing base",function()
    local a=book("A",10)
    a:turn(11);flags.ignore=true;a:updateProgress(false,true);drain()
    assert(server.A=="10" and a.go7_anchor.xp=="10" and #puts==1)
    flags.ignore=false;a:close();drain()
    assert(server.A=="11" and empty() and #puts==2)
end)
test("manual request in B resumes pending A",function()
    book("A",10):close(12)
    local b=book("B",30)
    b:updateProgress(false,true);drain()
    assert(server.A=="12" and server.B=="30" and empty() and #puts==1)
end)
test("inconsistent intermediate marker cannot authorize a rewind",function()
    book("A",10):close(12);restart();server.A="18"
    local q=package.loaded.json.decode(files[path])
    q.entries["scope:A"].attempt="18"
    files[path]=package.loaded.json.encode(q)
    book("B",30);drain()
    assert(row().conflict and server.A=="18" and #puts==0)
end)
test("failed manual action never immediately retries the selected book",function()
    book("A",10):close(12);restart()
    local a=book("A",12)
    flags.ignore=true;a:updateProgress(false,true);drain()
    assert(server.A=="10" and #puts==1 and row().xp=="12")
end)
test("return to an old base does not silently resolve a conflict",function()
    radio=true;flags.sync_begin=true;flags.sync_held=true
    book("A",10):close(12);server.A="15";drain()
    assert(row().conflict)
    server.A="10";local a=book("A",12)
    a:updateProgress(false,true);drain()
    awake=false;a:onSuspend();drain()
    assert(#puts==0 and row().conflict and server.A=="10")
end)

-- Exercise the automatic comparison through the actual reader callbacks.
local ui=package.loaded["ui/uimanager"]
function ui:show(w)
    if w.buttons then assert(not dialog);dialog=w elseif w.timeout then alerts[#alerts+1]=w.text end
end
function ui:close(w)
    assert(w)
    if dialog==w then dialog=nil end
    if w.dismiss_callback then w.dismiss_callback() end
end
assert(loadfile("tests/progress_menu.lua") or loadfile("progress_menu.lua"))()
package.loaded.Spore={new_from_lua=function(spec)
    assert(spec.methods.update_progress.path=="/api/v1/progress")
    flags.explicit=true
    return {}
end}
local function setup(xp)
    flags.auto_pull,flags.show_conflicts,flags.navigate=true,true,true
    flags.source,flags.label="other","Metalio"
    server.A=tostring(xp)
end
local function queued(xp)
    book("A",10):close(12);restart();setup(xp)
end
local function prompt()
    assert(dialog and dialog.title=="Конфликт прогресса" and #dialog.buttons==1 and #dialog.cards==2)
    assert(radio and #puts==0 and #alerts==0)
    local labels={}
    for _,v in ipairs(dialog.labels) do if v.text then labels[#labels+1]=v.text end end
    assert(table.concat(labels,"|"):find("Metalio",1,true))
end
local function choose(i)
    local cb=dialog:action(i)
    cb();cb();drain()
    assert(not dialog and not temporary)
end
local function wake(a)
    awake=false;a:onSuspend();drain()
    awake=true;a:onResume();drain()
end
test("prompt pending vs remote ahead and use server",function()
    queued(16);local a=book("A",12);drain();prompt()
    assert(a:getLastProgress()=="12" and row().conflict)
    choose(1)
    assert(a:getLastProgress()=="16" and empty() and #puts==0 and gets==1)
end)
test("prompt on wake and explicit local choice",function()
    flags.auto_pull=false;local a=book("A",10)
    a:turn(13);setup(18);wake(a);prompt();choose(2)
    assert(flags.explicit and server.A=="13" and #puts==1 and gets==3 and a:getLastProgress()=="13")
end)
test("dismissal lasts across wake and restart until server changes",function()
    queued(17);local a=book("A",12);drain();prompt();choose(3)
    wake(a);assert(not dialog and row().conflict and #puts==0)
    restart();a=book("A",12);drain();assert(not dialog and #puts==0)
    flags.stamp=33;wake(a);prompt();choose(3)
    assert(server.A=="17" and a:getLastProgress()=="12")
end)
test("tap outside dismisses, manual compare remains available",function()
    queued(16);local a=book("A",12);drain();prompt()
    local w=dialog;dialog=nil;w.tap_close_callback();drain()
    wake(a);assert(not dialog)
    a:onGoSevenCompareProgress();drain()
    assert(dialog and dialog.title=="Позиции расходятся");choose(3)
end)
test("different local position reopens dismissed comparison",function()
    queued(18);local a=book("A",12);drain();prompt();choose(3)
    a:turn(14);wake(a);prompt();choose(3)
end)
test("auto pull off never polls for conflicts",function()
    setup(8);flags.auto_pull=false;local a=book("A",10);drain();wake(a)
    assert(not dialog and gets==0 and #puts==0 and not radio)
end)
test("prompt off preserves guarded auto load and ignores rewind",function()
    setup(8);flags.show_conflicts=false;local a=book("A",10);drain()
    assert(not dialog and a:getLastProgress()=="10")
    server.A="19";wake(a);assert(not dialog and a:getLastProgress()=="19" and #puts==0)
end)
test("prompt off preserves unsent changes",function()
    queued(16);flags.show_conflicts=false;local a=book("A",12);drain()
    assert(a:getLastProgress()=="12" and not dialog and row().conflict and #puts==0)
end)
test("fresh remote rewind prompts but old or own records do not",function()
    setup(8);radio=true;local a=book("A",10);drain();prompt();choose(3);assert(radio)
    flags.source="reader";server.A="9";wake(a);assert(not dialog)
    flags.source="other";G_reader_settings:saveSetting("go7_progress_stamps",{A=40})
    wake(a);assert(not dialog and a:getLastProgress()=="10" and #puts==0)
end)
test("clean forward and equal stay silent",function()
    setup(14);local a=book("A",10);drain();wake(a)
    assert(not dialog and a:getLastProgress()=="14" and #puts==0 and #alerts==0)
end)
test("offline and invalid targets stay silent",function()
    queued(18);flags.offline=true;local a=book("A",12);drain()
    assert(not dialog and gets==0 and not radio)
    flags.offline=false;server.A="invalid";wake(a)
    assert(not dialog and a:getLastProgress()=="12" and #puts==0 and #alerts==0)
end)
test("only queued local progress advances normally",function()
    queued(10);local a=book("A",12);drain()
    assert(not dialog and empty() and a:getLastProgress()=="12" and server.A=="12" and #puts==1)
end)
test("equal pending target clears without a write",function()
    queued(12);book("A",12);drain();assert(empty() and not dialog and gets==1 and #puts==0)
end)
test("read-only prompt while close queue paused",function()
    queued(17);flags.close_push=false;book("A",12);drain();prompt();choose(3)
    assert(row().xp=="12" and #puts==0)
end)
test("page movement while opening defers dialog",function()
    setup(8);local a=book("A",10);tick();a:turn(11);drain()
    assert(not dialog and #puts==0 and a:getLastProgress()=="11")
    wake(a);prompt();choose(3)
end)
test("server changes block an immediate upload and a late pull",function()
    queued(17);local a=book("A",12);drain();prompt();server.A="18";choose(2)
    assert(row().conflict and #puts==0 and a:getLastProgress()=="12" and alerts[1]:find("изменилась"))
    alerts={};wake(a);prompt();flags.stamp=99;flags.tickUs=131000000;choose(1)
    assert(row().conflict and a:getLastProgress()=="12" and #puts==0)
end)
test("turn closes prompt and invalidates callback",function()
    queued(18);local a=book("A",12);drain();prompt();local cb=dialog:action(2)
    a:turn(13);cb();drain();assert(not dialog and #puts==0 and a:getLastProgress()=="13")
end)
test("sleep interrupts a prompt without dismissing it forever",function()
    queued(18);local a=book("A",12);drain();prompt();local stale=dialog:action(2)
    wake(a);stale();drain();prompt();choose(3)
end)
test("both moved since last match without a queued row",function()
    setup(10);local a=book("A",10);drain()
    flags.close_push=false;a:close(12);restart();flags.stamp=32;server.A="18"
    a=book("A",12);drain();prompt();choose(3)
    assert(a:getLastProgress()=="12" and not row())
end)
test("local only change does not cause a prompt",function()
    setup(10);local a=book("A",10);drain()
    a:turn(11);wake(a);assert(not dialog and #puts==0 and a:getLastProgress()=="11")
end)
test("opt out before response stops dialog",function()
    setup(8);book("A",10);tick();flags.show_conflicts=false;drain()
    assert(not dialog and #puts==0 and gets==1)
end)
test("first conflict with no saved base survives restart without queue",function()
    flags.close_push=false;local a=book("A",10)
    a:turn(12);setup(18);wake(a);prompt();choose(3)
    a:close();restart();a=book("A",12);drain()
    assert(not dialog and a:getLastProgress()=="12" and #puts==0)
    server.A="19";wake(a);prompt();choose(3)
end)
test("failed queue comparison does not immediately retry or send",function()
    queued(18);flags.fail=true;book("A",12);drain()
    assert(not dialog and gets==1 and #puts==0 and row().xp=="12")
end)
test("account change after prompt blocks explicit overwrite",function()
    queued(18);local a=book("A",12);drain();prompt()
    a.settings.username="different";choose(2)
    assert(#puts==0 and a:getLastProgress()=="12" and row().conflict)
end)
test("two devices with identical display names are distinct",function()
    queued(18);local a=book("A",12);drain();prompt()
    flags.source="another";choose(2)
    assert(#puts==0 and a:getLastProgress()=="12" and row().conflict)
    assert(alerts[1]:find("изменилась"))
end)

-- Page mode can replace the exact first character of an EPUB heading with
-- the preceding empty link. Page numbers alone cannot prove equivalence.
local parent="/body/DocFragment[18]/body/div/div/div[1]"
local marker=parent.."/a"
local first=parent.."/h1/a/text().0"
local title="/body/DocFragment[18]/body/div[1]/div[1]/div[1]/h1[1]/a[1]/text()[1].0"
local inside=parent.."/h1/a/text().1"
local paragraph="/body/DocFragment[18]/body/div/div/p[8]/text()."
local order={["9"]=1,[marker]=2,[title]=3,[first]=3,[inside]=4,
    [paragraph.."950"]=5,[paragraph.."955"]=6,[paragraph.."963"]=7,["12"]=8}
local function positionBook(xp)
    local function page(x) return order[x] and (tonumber(x) or 10) end
    local d={file="A.epub",info={},getCurrentPage=function() return page(xp) end,
        getPageCount=function() return 100 end,
        isXPointerInDocument=function(_,x) return page(x)~=nil end,
        getPageFromXPointer=function(_,x) return page(x) end,
        getPageXPointer=function(_,n) return n==10 and marker or tostring(n) end,
        getNormalizedXPointer=function(_,x) return x==title and first or x end,
        getTextFromXPointer=function(_,x) return x==marker and "" or "title" end,
        getNextVisibleChar=function(_,x) return x==marker and first or inside end,
        getPosFromXPointer=function() return 1080 end,
        compareXPointers=function(_,a,b) return order[a]<order[b] and 1 or order[a]==order[b] and 0 or -1 end}
    local p={path="mock",device_id="reader",onReaderReady=function() end,
        settings={username="user",userkey="secret",custom_server="https://sync.crosspointreader.com"},
        ui={document=d,rolling={current_page=page(xp),xpointer=xp}},
        getDocumentDigest=function() return "A" end,getLastProgress=function() return xp end,
        getLastPercent=function() return page(xp)/100 end,getProgress=function() end,updateProgress=function() end,
        syncToProgress=function(self,x) self:turn(x) end}
    function p:turn(x)
        xp=x
        self.ui.rolling.current_page=page(x)
        self.ui.rolling.xpointer=x
        self:onPageUpdate(page(x))
    end
    register(p);p:onReaderReady()
    return p,d
end
test("empty page anchor on open permits a fresh forward pull",function()
    setup(12);local a=positionBook(title);a:turn(marker);drain()
    assert(not dialog and a:getLastProgress()=="12" and gets==1 and #puts==0)
end)
test("heading normalization while a GET is running",function()
    setup(12);local a=positionBook(title);tick();assert(gets==1)
    a:turn(marker);drain()
    assert(a:getLastProgress()=="12" and not dialog and #puts==0)
end)
test("wake after offline heading normalization",function()
    setup(12);flags.fail=true;local a=positionBook(title);a:turn(marker);drain()
    flags.fail=false;wake(a)
    assert(a:getLastProgress()=="12" and not dialog and #puts==0)
end)
for _,pair in ipairs({{title,marker},{marker,title}}) do
    test("persisted heading matches after restart from "..(pair[1]==marker and "anchor" or "text"),function()
        setup(pair[1]);flags.stamp=40;positionBook(pair[1]);drain()
        restart();setup(12);flags.stamp=41;local a=positionBook(pair[2]);drain()
        assert(a:getLastProgress()=="12" and not dialog and #puts==0)
    end)
end
test("previous exact base from 1.3 matches live heading",function()
    G_reader_settings:saveSetting("go7_comparison_state",{["scope:A"]={base="go7:"..title}})
    setup(12);local a=positionBook(title);a:turn(marker);drain()
    assert(a:getLastProgress()=="12" and not dialog and #puts==0)
end)
test("previous unrelated base survives a heading alias",function()
    setup(9);positionBook("9");drain()
    restart();setup(12);flags.stamp=42;local a=positionBook(title);a:turn(marker);drain()
    prompt();choose(3);assert(a:getLastProgress()==marker)
end)
test("server and local variants of one heading do not move or write",function()
    setup(marker);local a=positionBook(title);drain()
    assert(not dialog and a:getLastProgress()==title and #puts==0)
end)
test("changed paragraph offsets on the same line still conflict",function()
    local a=positionBook(paragraph.."950");a:turn(paragraph.."955")
    setup(paragraph.."963");wake(a);prompt();choose(3)
    assert(a:getLastProgress()==paragraph.."955" and #puts==0)
end)
test("first character movement in heading still conflicts",function()
    local a=positionBook(title);a:turn(inside);setup(12);wake(a);prompt();choose(3)
    assert(a:getLastProgress()==inside)
end)
test("real turn on same page during GET cancels deferred pull",function()
    setup(12);local a=positionBook(title);tick();a:turn(paragraph.."950");drain()
    assert(not dialog and a:getLastProgress()==paragraph.."950" and #puts==0)
end)
test("fresh remote rewind after heading normalization prompts",function()
    setup(9);local a=positionBook(title);a:turn(marker);drain();prompt();choose(3)
    assert(a:getLastProgress()==marker)
end)
test("stale update does not advance over a heading",function()
    setup(12);G_reader_settings:saveSetting("go7_progress_stamps",{A=40})
    local a=positionBook(title);a:turn(marker);drain()
    assert(not dialog and a:getLastProgress()==marker and #puts==0)
end)
test("no heading-only progress on close or sleep",function()
    radio=true;flags.sync_begin=true;flags.sync_held=true
    local a=positionBook(marker);a:turn(title);server.A=marker;wake(a)
    a:onCloseDocument();drain()
    assert(empty() and gets==0 and #puts==0)
end)
test("heading cannot authorize a manual write from a different base",function()
    local a=positionBook(title);a:turn("12");server.A=marker
    a:updateProgress(false,true);drain()
    assert(gets==1 and #puts==0 and server.A==marker)
end)
test("unsent row stays protected against a different server address",function()
    flags.demand=false;local a=positionBook(marker);a:turn("12");a:onCloseDocument();drain()
    assert(row().base==marker and row().xp=="12")
    flags.demand=true;restart();setup(title);positionBook("12");drain();prompt();choose(3)
    assert(row().conflict and row().xp=="12" and #puts==0)
end)
for name,alter in pairs({
    ["nonempty anchor"]=function(d) d.getTextFromXPointer=function() return "text" end end,
    ["different line"]=function(d) d.getPosFromXPointer=function(_,x) return x==marker and 1000 or 1080 end end,
    ["different page start"]=function(d) d.getPageXPointer=function() return paragraph.."950" end end,
    ["missing DOM support"]=function(d) d.getNormalizedXPointer=nil end,
    ["engine error"]=function(d) d.getNextVisibleChar=function() error("unavailable") end end,
    ["intervening character"]=function(d) d.getNextVisibleChar=function() return inside end end,
    ["scroll mode"]=function(_,a) a.view={view_mode="scroll"} end,
    ["reader scroll mode"]=function(_,a) a.ui.view={view_mode="scroll"} end,
    ["unknown document order"]=function(d) d.compareXPointers=function() return nil end end,
    ["different heading"]=function(d) d.getNextVisibleChar=function() return parent.."/h2/text().0" end end,
}) do
    test("strict comparison for "..name,function()
        local a,d=positionBook(title);alter(d,a);a:turn(marker);setup(12);wake(a)
        prompt();choose(3);assert(a:getLastProgress()==marker and #puts==0)
    end)
end
test("auto pull disabled ignores heading drift",function()
    setup(12);flags.auto_pull=false;local a=positionBook(title);a:turn(marker);wake(a)
    assert(not dialog and a:getLastProgress()==marker and gets==0 and #puts==0)
end)
test("prompt disabled protects a real same-page move",function()
    local a=positionBook(paragraph.."950");a:turn(paragraph.."955")
    setup(12);flags.show_conflicts=false;wake(a)
    assert(not dialog and a:getLastProgress()==paragraph.."955" and #puts==0)
end)
test("manual choice rechecks exact address even at heading",function()
    server.A="12";local a=positionBook(title);a:onGoSevenCompareProgress();drain()
    assert(dialog);a:turn(marker);choose(2)
    assert(#puts==0 and server.A=="12" and a:getLastProgress()==marker)
end)
test("a real paragraph change after a verified heading remains protected",function()
    setup(title);local a=positionBook(title);drain()
    a:turn(marker);a:turn(paragraph.."955");server.A="12";flags.stamp=45
    wake(a);prompt();choose(3)
    assert(a:getLastProgress()==paragraph.."955" and #puts==0)
end)

-- One temporary connection spans the dialog and all requests after a choice.
for _,side in ipairs({1,2,3}) do
    test("automatic conflict holds Wi-Fi until choice "..side,function()
        queued(18);local a=book("A",12);drain();prompt()
        assert(temporary and flags.borrows==1 and not flags.releases)
        choose(side)
        assert(flags.borrows==1 and flags.releases==1 and not radio)
        assert(gets==({1,3,1})[side] and #puts==(side==2 and 1 or 0))
        assert(a:getLastProgress()==(side==1 and "18" or "12"))
    end)
end
test("expired conflict reconnects and rechecks before writing",function()
    queued(18);book("A",12);drain();prompt()
    temporary,radio=false,false;server.A="19";choose(2)
    assert(flags.borrows==2 and flags.releases==1 and not radio)
    assert(gets==2 and #puts==0 and row().conflict and server.A=="19")
end)
test("sleep releases a pending choice and never submits it",function()
    queued(18);local a=book("A",12);drain();prompt()
    local stale=dialog:action(2)
    flags.sync_begin,flags.sync_held=true,true
    awake=false;a:onSuspend();drain();stale()
    assert(not dialog and not radio and flags.releases==1 and gets==1 and #puts==0)
    assert(row().conflict)
end)
test("demand disabled during choice releases temporary Wi-Fi",function()
    queued(18);book("A",12);drain();prompt()
    flags.demand=false;choose(2)
    assert(not radio and flags.releases==1 and gets==1 and #puts==0 and row().conflict)
end)
test("conflict on existing Wi-Fi never switches it off",function()
    queued(18);radio=true;book("A",12);drain();prompt()
    assert(not temporary);choose(1)
    assert(radio and not flags.releases and gets==1 and #puts==0)
end)
test("outside dismissal releases immediately and ignores stale choice",function()
    queued(18);book("A",12);drain();prompt()
    local w=dialog;dialog=nil;w.tap_close_callback();w:action(2)();drain()
    assert(not radio and flags.releases==1 and #puts==0 and row().conflict)
end)
test("stale dismiss callback cannot cancel an accepted choice",function()
    queued(18);local a=book("A",12);drain();prompt()
    local stale=dialog.tap_close_callback
    dialog:action(1)();stale();drain()
    assert(a:getLastProgress()=="18" and flags.borrows==1 and flags.releases==1 and not radio)
end)

-- Regression cases for interrupted comparisons, queue handoff and auto-pull.
test("pending preflight and queue use one connection with independent GETs",function()
    queued(10);book("A",12);drain()
    assert(gets==3 and #puts==1 and empty() and not radio)
    assert(flags.borrows==1 and flags.releases==1)
end)
test("queued preflight cannot authorize a later write",function()
    queued(10);book("A",12);tick();tick()
    assert(temporary and gets==1 and #puts==0)
    server.A="19";drain()
    assert(gets==2 and #puts==0 and row().conflict and not radio)
end)
test("disabling queue after handoff releases Wi-Fi without writing",function()
    queued(10);book("A",12);tick();tick()
    flags.close_push=false;drain()
    assert(not radio and flags.releases==1 and gets==1 and #puts==0 and row())
end)
test("expiry after comparison GET forces another GET before PUT",function()
    queued(18);book("A",12);drain();prompt()
    dialog:action(2)();tick()
    assert(gets==2 and #puts==0)
    temporary,radio=false,false;server.A="19";drain()
    assert(flags.borrows==2 and not radio and gets==3 and #puts==0 and row().conflict)
    assert(alerts[1]:find("изменилась"))
end)
test("expiry before verification retries GET only",function()
    queued(18);book("A",12);drain();prompt()
    dialog:action(2)();tick();tick();tick()
    assert(gets==2 and #puts==1)
    temporary,radio=false,false;drain()
    assert(flags.borrows==2 and not radio and gets==3 and #puts==1 and empty())
end)
test("a second expiry is bounded and retains pending progress",function()
    queued(18);book("A",12);drain();prompt()
    temporary,radio=false,false
    dialog:action(2)();tick()
    temporary,radio=false,false;drain()
    assert(flags.borrows==2 and #puts==0 and row().conflict and not radio)
end)
test("an older reply cannot create a two-sided conflict",function()
    setup(10);flags.stamp=40;local a=book("A",10);drain()
    a:turn(12);flags.stamp=39;server.A="19";wake(a)
    assert(not dialog and a:getLastProgress()=="12" and #puts==0)
    flags.stamp=41;wake(a);prompt();choose(3)
end)
test("a stale queue read cannot authorize a write or mark a conflict",function()
    setup(10);flags.stamp=40;local a=book("A",10);drain()
    flags.stamp=39;a:close(12);drain()
    assert(#puts==0 and row() and not row().conflict)
    restart();setup(19);book("A",12);drain()
    assert(#puts==0 and not dialog and row() and not row().conflict)
end)
test("confirmed server time does not leak to another account",function()
    setup(10);flags.stamp=40;book("A",10);drain()
    restart();setup(19);flags.stamp=33;local a=book("A",10,"other");drain()
    assert(a:getLastProgress()=="19" and #puts==0 and not dialog)
end)
test("local-only check keeps the base when close sending is off",function()
    flags.close_push=false;local a=book("A",10);a:turn(12)
    setup(10);wake(a);assert(not dialog)
    a:close();restart();setup(18);flags.stamp=32
    a=book("A",12);drain();prompt();choose(3)
    assert(a:getLastProgress()=="12" and #puts==0 and empty())
end)
test("offline close without queue still protects a local change after restart",function()
    flags.close_push=false;local a=book("A",10);a:close(12);restart()
    setup(18);a=book("A",12);drain();prompt();choose(3)
    assert(a:getLastProgress()=="12" and #puts==0 and empty())
end)
local indexed="/body/DocFragment[18]/body/div[1]/div[1]/p[8]/text()[1].950"
local exact=paragraph.."950"
order[indexed]=order[exact]
local function textBook(xp)
    local a,d=positionBook(xp)
    d.getNormalizedXPointer=function(_,x) return x==indexed and exact or x end
    return a,d
end
test("identical text character with explicit indexes is not a rewind",function()
    setup(indexed);local a=textBook(exact);drain()
    assert(not dialog and a:getLastProgress()==exact and #puts==0)
end)
test("normalization while reading a reply does not cancel a safe forward pull",function()
    setup(12);local a=textBook(indexed);tick();a:turn(exact);drain()
    assert(not dialog and a:getLastProgress()=="12" and #puts==0)
end)
test("same character after restart still matches the saved base",function()
    setup(indexed);textBook(indexed);drain()
    restart();setup(12);flags.stamp=42;local a=textBook(exact);drain()
    assert(not dialog and a:getLastProgress()=="12" and #puts==0)
end)
test("one different offset stays protected even if normalization collapses it",function()
    local a,d=textBook(indexed);a:turn(paragraph.."955")
    d.getNormalizedXPointer=function() return exact end
    setup(12);wake(a);prompt();choose(3)
    assert(a:getLastProgress()==paragraph.."955" and #puts==0)
end)
test("invalid or contradictory normalization stays strict",function()
    local a,d=textBook(indexed);a:turn(exact)
    d.compareXPointers=function() return -1 end
    setup(12);wake(a);prompt();choose(3)
    assert(a:getLastProgress()==exact and #puts==0)
end)
test("server still at the original character after a local turn",function()
    local a=textBook(indexed);a:turn(paragraph.."955");setup(exact);wake(a)
    assert(not dialog and a:getLastProgress()==paragraph.."955" and #puts==0)
    server.A="12";flags.stamp=35;wake(a);prompt();choose(3)
end)
test("normalized original character after restart cannot cause a false conflict",function()
    setup(indexed);flags.close_push=false;local a=textBook(indexed);drain()
    a:turn(paragraph.."955");a:onCloseDocument();drain()
    restart();setup(exact);flags.stamp=32;a=textBook(paragraph.."955");drain()
    assert(not dialog and a:getLastProgress()==paragraph.."955" and #puts==0)
    server.A="12";flags.stamp=33;wake(a);prompt();choose(3)
end)
test("normalized text does not authorize queue writes",function()
    local a=textBook(indexed);a:turn(paragraph.."955");a:onCloseDocument()
    restart();setup(exact);textBook(paragraph.."955");drain();prompt();choose(3)
    assert(row().conflict and #puts==0)
end)
test("manual choice still requires the exact text address",function()
    server.A="12";local a=textBook(indexed);a:onGoSevenCompareProgress();drain()
    assert(dialog);a:turn(exact);choose(2)
    assert(server.A=="12" and #puts==0)
end)
test("stale preflight blocks guarded push and sleep",function()
    setup(10);flags.stamp=40;local a=book("A",10);drain()
    a:turn(12);flags.stamp=39;a:updateProgress(false,true);drain()
    assert(#puts==0 and a.go7_anchor.xp=="10")
    radio=true;flags.sync_begin=true;flags.sync_held=true
    awake=false;a:onSuspend();drain()
    assert(#puts==0 and server.A=="10" and a.go7_anchor.xp=="10")
end)
test("queue ignores a readback older than its preflight",function()
    flags.stamp=40;book("A",10):close(12)
    tick();tick();tick();assert(#puts==1)
    flags.stamp=39;drain()
    assert(row() and not row().conflict and not radio)
    flags.stamp=41;restart();book("A",12);drain()
    assert(empty() and #puts==1)
end)
test("same-second edits on both devices still require a decision",function()
    setup(10);local a=book("A",10);drain()
    a:turn(11);server.A="12";wake(a);prompt();choose(3)
    assert(a:getLastProgress()=="11" and #puts==0)
end)
test("a later switch back still uses the first account's time",function()
    setup(10);flags.stamp=40;book("A",10);drain()
    restart();setup(10);flags.stamp=32;book("A",10,"other");drain()
    restart();setup(19);flags.stamp=39;local a=book("A",10);drain()
    assert(not dialog and #puts==0 and a:getLastProgress()=="10")
end)
test("connection lost after GET cannot reuse the old permission to write",function()
    queued(18);book("A",12);drain();prompt()
    dialog:action(2)();tick()
    flags.offline=true;tick();server.A="19";flags.offline=false;drain()
    assert(gets==3 and #puts==0 and server.A=="19" and row().conflict)
end)
test("existing Wi-Fi is not reenabled if turned off during comparison",function()
    queued(18);radio=true;book("A",12);drain();prompt()
    radio=false;choose(2)
    assert(not radio and flags.borrows==1 and #puts==0 and row().conflict)
end)

local function hasNewer(index)
    for _,w in ipairs(dialog.cards[index][1][1]) do
        if w.text and w.text:find("Новее",1,true) then return true end
    end
    return false
end
test("newer label follows the resolved address after PageUpdate",function()
    local a=book("A",10)
    local old,cb=ui.nextTick
    ui.nextTick=function(_,fn) cb=fn end
    a:onPageUpdate(11)
    assert(cb and not a.go7_local_move.xp)
    a:turn(11);cb();ui.nextTick=old
    setup(15);flags.stamp=os.time()-180
    a:onGoSevenCompareProgress();drain()
    assert(not hasNewer(1) and hasNewer(2));choose(3)
    a.go7_local_move.at=os.time()-360
    a:onGoSevenCompareProgress();drain()
    assert(hasNewer(1) and not hasNewer(2));choose(3)
    a.go7_local_move.at=flags.stamp
    a:onGoSevenCompareProgress();drain()
    assert(not hasNewer(1) and not hasNewer(2));choose(3)
end)
test("queued time alone cannot label either location newer",function()
    queued(18);book("A",12);drain();prompt()
    assert(not hasNewer(1) and not hasNewer(2));choose(3)
end)
test("same page movement invalidates the displayed local time",function()
    local a=positionBook("9");a:turn(paragraph.."950");a:turn(paragraph.."955")
    setup(12);a:onGoSevenCompareProgress();drain()
    assert(not hasNewer(1) and not hasNewer(2));choose(3)
end)
test("a delayed page update cannot relabel a server pull",function()
    local old,cb=ui.nextTick
    local a=book("A",10)
    ui.nextTick=function(_,fn) cb=fn end
    a:turn(11);ui.nextTick=old
    setup(16);a:onGoSevenCompareProgress();drain();choose(1);cb()
    assert(a:getLastProgress()=="16" and not a.go7_local_move and #puts==0)
end)

test("fresh conflict applies the displayed address offline without reconnecting",function()
    queued(18);local a=book("A",12);drain();prompt()
    server.A="19";flags.tickUs=129999999;temporary,radio=false,false;flags.offline=true
    local tap=dialog:action(1)
    tap();tap()
    assert(a:getLastProgress()=="18" and not dialog and row().conflict)
    drain()
    assert(gets==1 and #puts==0 and flags.borrows==1 and not radio and empty() and server.A=="19")
end)
test("time spent before rendering the dialog counts toward expiry",function()
    queued(18);local a=book("A",12);tick();assert(gets==1 and not dialog)
    flags.tickUs=130000000;drain();prompt()
    server.A="19";choose(1)
    assert(gets==2 and #puts==0 and row().conflict and a:getLastProgress()=="12")
end)
test("late remote choice reconnects and checks the server before navigation",function()
    queued(18);local a=book("A",12);drain();prompt()
    flags.tickUs=165000000;temporary,radio=false,false;choose(1)
    assert(gets==2 and #puts==0 and flags.borrows==2 and not radio and empty() and a:getLastProgress()=="18")
end)
test("late remote choice cannot fall back to the menu after a failed request",function()
    queued(18);local a=book("A",12);drain();prompt()
    flags.tickUs=130000000;flags.fail=true;choose(1)
    assert(gets==2 and #puts==0 and row().conflict and a:getLastProgress()=="12")
end)
for _,what in ipairs({"file","session","layout","target","page","disabled"}) do
    test("fresh remote choice checks "..what,function()
        queued(18);local a=book("A",12);drain();prompt()
        local d=a.ui.document
        if what=="file" then otherFile="changed"
        elseif what=="session" then a.settings.username="other"
        elseif what=="layout" then d.getPageCount=function() return 101 end
        elseif what=="target" then d.isXPointerInDocument=function(_,xp) return xp~="18" end
        elseif what=="page" then d.getPageFromXPointer=function(_,xp) return xp=="18" and 19 or tonumber(xp) end
        else flags.demand=false end
        choose(1)
        assert(gets==1 and #puts==0 and row().conflict and a:getLastProgress()=="12" and not radio)
    end)
end
test("sleep invalidates the displayed remote position",function()
    queued(18);local a=book("A",12);drain();prompt()
    local stale=dialog:action(1)
    awake=false;a:onSuspend();drain();stale();drain()
    assert(gets==1 and #puts==0 and row().conflict and a:getLastProgress()=="12" and not radio)
end)
test("a fresh menu never authorizes an unchecked local write",function()
    queued(18);local a=book("A",12);drain();prompt()
    flags.tickUs=100000001;server.A="19";choose(2)
    assert(gets==2 and #puts==0 and server.A=="19" and row().conflict and a:getLastProgress()=="12")
end)

local function progressLines()
    local lines={}
    for _,w in ipairs(dialog.labels) do
        if w.text:find("Страница ",1,true)==1 then lines[#lines+1]=w.text end
    end
    assert(#lines==2)
    return lines[1],lines[2]
end
test("Readest percentage cannot reverse BOOX page order in an automatic conflict",function()
    setup(421);flags.pages,flags.remotePct,flags.label=939,0.4546,"Readest"
    local a=book("A",422);drain()
    assert(dialog and dialog.title=="Конфликт прогресса")
    local remote,here=progressLines()
    assert(remote=="Страница 421 из 939  ·  44,83%",remote)
    assert(here=="Страница 422 из 939  ·  44,94%  ·  дальше",here)
    choose(3)
    assert(a:getLastProgress()=="422" and #puts==0)
end)
test("manual comparison uses the BOOX layout but rechecks the original server percentage",function()
    flags.pages,flags.remotePct,server.A=939,0.43,"422"
    local a=book("A",421);a:onGoSevenCompareProgress();drain()
    local remote,here=progressLines()
    assert(remote=="Страница 422 из 939  ·  44,94%  ·  дальше",remote)
    assert(here=="Страница 421 из 939  ·  44,83%",here)
    flags.remotePct=0.431
    choose(2)
    assert(gets==2 and #puts==0 and alerts[1]:find("изменилась"))
end)
test("identical addresses from different readers display identical percentages",function()
    flags.pages,flags.remotePct,server.A=939,0.4546,"421"
    local a=book("A",421);a:onGoSevenCompareProgress();drain()
    local remote,here=progressLines()
    assert(remote==here and remote=="Страница 421 из 939  ·  44,83%")
    choose(1)
    assert(#puts==0)
end)

test("repeated resume preserves the conflict connection",function()
    queued(16);local a=book("A",12);drain();prompt()
    a:onResume();drain()
    assert(not flags.interrupted and temporary and dialog)
    choose(2)
    assert(server.A=="12" and flags.borrows==1 and flags.releases==1 and #puts==1)
end)
test("repeated resume preserves an active queue",function()
    book("A",10):close(12);restart();local b=book("B",30)
    tick();assert(temporary and gets==1)
    b:onResume();drain()
    assert(not flags.interrupted and empty() and #puts==1 and not radio)
end)
test("manual push hands Wi-Fi to an unrelated queued book",function()
    book("A",10):close(12);local b=book("B",30)
    b:turn(31);b:updateProgress(false,true);drain()
    assert(server.A=="12" and server.B=="31" and empty() and #puts==2 and gets==4)
    assert(flags.borrows==1 and flags.releases==1 and not radio)
end)
test("fast remote choice hands Wi-Fi to an unrelated queued book",function()
    book("A",10):close(12);flags.navigate=true;server.B="35"
    local b=book("B",30);b:onGoSevenCompareProgress();drain()
    choose(1)
    assert(server.A=="12" and b:getLastProgress()=="35" and empty() and gets==3 and #puts==1)
    assert(flags.borrows==1 and flags.releases==1 and not radio)
end)
test("queue checks the same open EPUB once per request",function()
    book("A",10):close(12);restart();book("A",12);flags.hashes=0;drain()
    assert(empty() and gets==2 and #puts==1 and flags.hashes==3)
end)
test("reopened at a different position does not power the radio for a stale row",function()
    book("A",10):close(12);restart();book("A",13);drain()
    assert(row().xp=="12" and gets==0 and #puts==0 and not flags.borrows)
end)
test("damaged queue blocks guarded push",function()
    files[path]="broken";local a=book("A",10);a:turn(11)
    a:updateProgress(false,true);drain()
    assert(server.A=="10" and #puts==0 and files[path]=="broken")
end)
test("damaged queue blocks sleep push after preflight",function()
    flags.sync_begin,flags.sync_held,radio=true,true,true
    local a=book("A",10);a:turn(11);awake=false;a:onSuspend()
    tick();tick();assert(gets==1 and #puts==0)
    files[path]="broken";drain()
    assert(server.A=="10" and #puts==0 and files[path]=="broken")
end)
test("confirmed unchanged sleep skips CPU and network but wake still checks",function()
    setup(10);flags.sync_begin,flags.sync_held=true,true
    local a=book("A",10);drain()
    assert(gets==1 and not radio)
    awake=false;a:onSuspend();drain()
    assert(gets==1 and not flags.starts and not radio)
    server.A,flags.stamp="14",42;awake=true;a:onResume();drain()
    assert(gets==2 and a:getLastProgress()=="14" and not radio and #puts==0)
end)
test("confirmed unchanged sleep honors radio policy and later progress",function()
    setup(10);flags.sync_begin,flags.sync_held,radio,flags.off=true,true,true,true
    local a=book("A",10);drain()
    awake=false;a:onSuspend();drain()
    assert(gets==1 and not flags.starts and not radio)
    flags.auto_pull=false;awake,radio=true,true;a:onResume();drain()
    a:turn(11);awake=false;a:onSuspend();drain()
    assert(gets==3 and flags.starts==1 and #puts==1 and server.A=="11" and not radio)
end)
test("comparison distinguishes equivalent text addresses from two offsets",function()
    server.A=indexed;local a=textBook(exact)
    a:onGoSevenCompareProgress();drain()
    assert(dialog and #dialog.cards==2)
    local found=false
    for _,v in ipairs(dialog.labels) do
        assert(v.text~="На этой странице выбраны разные места")
        if v.text=="Один символ, разные адреса EPUB" then found=true end
    end
    assert(found);choose(3)
    assert(gets==1 and #puts==0)
end)

test("slow automatic GET limits Android settings checks while waiting",function()
    setup(14);local a=book("A",10);tick()
    assert(gets==1 and temporary)
    flags.latency,flags.checks=30,0
    for _=1,30 do tick() end
    assert(flags.checks<=6 and temporary and gets==1 and #puts==0)
    flags.auto_pull=false;drain()
    assert(not radio and a:getLastProgress()=="10" and not dialog)
end)
test("slow queue GET checks opt-out again when the reply arrives",function()
    book("A",10):close(12);tick();assert(gets==1 and temporary)
    flags.latency,flags.checks=30,0
    for _=1,30 do tick() end
    assert(flags.checks<=6 and temporary and #puts==0)
    flags.close_push=false;drain()
    assert(not radio and #puts==0 and row().xp=="12")
end)
test("changing a queued percentage with the same timestamp prevents stale upload",function()
    book("A",10):close(12);tick();tick()
    local q=package.loaded.json.decode(files[path])
    q.entries["scope:A"].pct=0.13
    files[path]=package.loaded.json.encode(q);drain()
    assert(gets==1 and #puts==0 and row().pct==0.13)
end)
test("queue checks a different file even if the current EPUB is valid",function()
    book("A",10):close(12);restart()
    local q=package.loaded.json.decode(files[path])
    q.entries["scope:A"].file="B.epub"
    files[path]=package.loaded.json.encode(q)
    book("A",12);drain()
    assert(gets==0 and #puts==0 and row())
end)
test("same page character movement still uploads after confirmation",function()
    setup(exact);flags.sync_begin,flags.sync_held,radio=true,true,true
    local a=textBook(exact);drain()
    a:turn(paragraph.."955");awake=false;a:onSuspend();drain()
    assert(gets==3 and #puts==1 and server.A==paragraph.."955")
end)
test("restored pending row bypasses unchanged optimization",function()
    setup(10);flags.sync_begin,flags.sync_held,radio=true,true,true
    local a=book("A",10);drain()
    files[path]=package.loaded.json.encode({version=1,entries={["scope:A"]={
        id="A",file="A.epub",base="9",xp="10",page=10,pct=0.1,at=1}}})
    awake=false;a:onSuspend();drain()
    assert(gets==2 and #puts==0 and empty() and flags.starts==1)
end)

test("sleep rejects a conflict arriving between GET and PUT",function()
    flags.sync_begin,flags.sync_held,radio=true,true,true
    local a=book("A",10);a:turn(11);awake=false;a:onSuspend()
    tick();tick();assert(gets==1 and #puts==0)
    files[path]=package.loaded.json.encode({version=1,entries={["scope:A"]={
        id="A",file="A.epub",base="10",xp="11",page=11,pct=0.11,at=1,conflict=true}}})
    drain()
    assert(row().conflict and #puts==0 and server.A=="10")
end)
test("a slow comparison cannot submit after opt-out",function()
    server.A="14";local a=book("A",10)
    a:onGoSevenCompareProgress();drain()
    flags.latency=3;dialog:action(2)()
    assert(gets==2 and #puts==0)
    tick();flags.demand=false;drain()
    assert(server.A=="14" and #puts==0 and not radio)
end)
test("expired comparison connection cannot strand another book",function()
    book("A",10):close(12);flags.navigate=true;server.B="35"
    local b=book("B",30);b:onGoSevenCompareProgress();drain()
    temporary,radio=false,false
    choose(1)
    assert(server.A=="12" and b:getLastProgress()=="35" and empty() and gets==3 and #puts==1)
    assert(flags.borrows==2 and flags.releases==1 and not radio)
end)
