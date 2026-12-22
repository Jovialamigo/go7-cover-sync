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
package.loaded.util={partialMD5=function(file) return otherFile or file:match("^(.*)%.epub$") end}
package.loaded["ffi/sha2"]={md5=function(s) return s:match("^user%z") and "scope" or s end}
package.loaded.datastorage={getPatchesDir=function() return "mock" end,getSettingsDir=function() return "settings" end}
package.loaded.device={model="go7"}
package.loaded.socket={gettime=function() return 100 end}
package.loaded.dispatcher={registerAction=function() end}
local j={env={[0]={NewStringUTF=function(_,s) return s end,ExceptionCheck=function() return 0 end}}}
function j:callObjectMethod(_,method,_,name,op)
    if method~="call" then return {} end
    if op=="borrow" then temporary=not radio;radio=true end
    if op=="finish" and temporary then temporary=false;radio=false end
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
    isSubProcessDone=function() return true end}
package.loaded.socketutil={}
local client={}
function client:get_progress(u,k,id,cb)
    gets=gets+1
    if flags.fail or not server[id] then return cb(false) end
    cb(true,{document=id,progress=server[id],percentage=(tonumber(server[id]) or 1)/100,timestamp=flags.stamp or 31,device_id=flags.source or "reader",device=flags.label})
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
    local d={file=id..".epub",info={},getCurrentPage=function() return page end,
        getPageCount=function() return 100 end,isXPointerInDocument=function(_,xp) return tonumber(xp)~=nil end,
        getPageFromXPointer=function(_,xp) return tonumber(xp) end,
        compareXPointers=function(_,a,b) return tonumber(a)<tonumber(b) and 1 or -1 end}
    local p={path="mock",device_id="reader",onReaderReady=function() end,
        settings={username=user or "user",userkey="secret",custom_server="https://sync.crosspointreader.com"},
        ui={document=d,rolling={current_page=page,xpointer=tostring(page)}},
        getDocumentDigest=function() return id end,getLastProgress=function() return tostring(page) end,
        getLastPercent=function() return page/100 end,getProgress=function() end,updateProgress=function() end,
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
local widget={new=function(_,t) return t end}
for _,name in ipairs({"textwidget","verticalgroup","verticalspan","linewidget"}) do
    package.loaded["ui/widget/"..name]=widget
end
package.loaded["ui/font"]={getFace=function(_,f) return f end}
package.loaded["ui/size"]={padding={large=10,default=5},line={thin=1}}
package.loaded["ui/widget/buttondialog"]={new=function(_,t)
    function t:getAddedWidgetAvailableWidth() return 900 end
    function t:addWidget(body) self.body=body end
    return t
end}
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
    assert(dialog and dialog.title=="Конфликт прогресса" and #dialog.buttons==3)
    assert(not temporary and #puts==0 and #alerts==0)
    local labels={}
    for _,v in ipairs(dialog.body) do if v.text then labels[#labels+1]=v.text end end
    assert(table.concat(labels,"|"):find("Metalio",1,true))
end
local function choose(i)
    local cb=dialog.buttons[i][1].callback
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
    assert(a:getLastProgress()=="16" and empty() and #puts==0 and gets==2)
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
test("server changes during choice block upload and move",function()
    queued(17);local a=book("A",12);drain();prompt();server.A="18";choose(2)
    assert(row().conflict and #puts==0 and a:getLastProgress()=="12" and alerts[1]:find("изменилась"))
    alerts={};wake(a);prompt();flags.stamp=99;choose(1)
    assert(row().conflict and a:getLastProgress()=="12" and #puts==0)
end)
test("turn closes prompt and invalidates callback",function()
    queued(18);local a=book("A",12);drain();prompt();local cb=dialog.buttons[2][1].callback
    a:turn(13);cb();drain();assert(not dialog and #puts==0 and a:getLastProgress()=="13")
end)
test("sleep interrupts a prompt without dismissing it forever",function()
    queued(18);local a=book("A",12);drain();prompt();local stale=dialog.buttons[2][1].callback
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
