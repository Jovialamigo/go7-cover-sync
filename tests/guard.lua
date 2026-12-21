-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Run from the repository root with LuaJIT. No files or network required
-- beyond reading the patch itself.
package.loaded.android = {app={activity={sdkVersion=33}}}
package.loaded.socket = {gettime=function() return 0 end}
local server = "https://sync.crosspointreader.com"
local heading = "/body/DocFragment[4]/body/h2[1]"
local node = heading .. "/text()[1]."
local para = "/body/DocFragment[5]/body/p[8]"
local mid = para .. "/text().12"
local pages = { cover = 1, saved = 20, [heading] = 50, [node.."0"] = 50,
                [para] = 60, [mid] = 61, next_page = 62 }
local plugin, doc, rolling, ui, timeout = {}, {}, {}, {}, {}
local response, pending, delayed, prompt, message, moves, stock, fail_target
local tests = 0

local function test(name, fn)
    rolling.current_page, rolling.xpointer = 20, "saved"
    plugin.settings = { custom_server = server, username = true, userkey = true }
    doc.file, plugin.ui.document = "example.epub", doc
    response, pending, delayed, prompt, message, fail_target = nil
    moves, stock = 0, 0
    timeout:set_timeout(2, 5)
    local ok, err = pcall(fn)
    assert(ok, name .. ": " .. tostring(err))
    tests = tests + 1
    print("ok " .. tests .. " - " .. name)
end

function ui:show(box)
    if box.ok_callback then prompt = box else message = box.text end
end
function ui:scheduleIn(seconds, fn)
    assert(seconds == 1.5)
    delayed = fn
end
function ui:getElapsedTimeSinceBoot() return 1 end
function timeout:set_timeout(block, total)
    self.block_timeout, self.total_timeout = block, total
end

package.loaded.userpatch = { registerPatchPluginFunc = function(name, fn)
    assert(name == "kosync")
    fn(plugin)
end }
package.loaded["ui/uimanager"] = ui
package.loaded["ui/network/manager"] = { willRerunWhenOnline = function() return false end }
for _, name in ipairs({"ui/widget/confirmbox", "ui/widget/infomessage", "ui/event"}) do
    package.loaded[name] = { new = function(_, box) return box end }
end
package.loaded.device = { model = "test-reader" }
package.loaded.datastorage = { getPatchesDir = function() return "." end }
package.loaded.socketutil = timeout
package.loaded.KOSyncClient = { new = function()
    return {
        client = { get_progress = function()
            assert(timeout.block_timeout == 15 and timeout.total_timeout == 20)
            if response == "failure" then error("wantread") end
            return response
        end },
        get_progress = function(self, _, _, _, callback)
            local ok, body = pcall(self.client.get_progress, self.client, {})
            assert(timeout.block_timeout == 2 and timeout.total_timeout == 5)
            if body == "pending" then pending = callback else callback(ok, body) end
        end,
    }
end }

doc.info = {}
function doc:getCurrentPage() return rolling.current_page end
function doc:getPageCount() return 100 end
function doc:isXPointerInDocument(xp) return pages[xp] ~= nil end
function doc:getPageFromXPointer(xp) return pages[xp] or 1 end
plugin.ui = { rolling = rolling, document = doc }
plugin.view = { view_mode = "page" }
plugin.device_id, plugin.path = "local", "."
function plugin:getDocumentDigest() return "synthetic" end
function plugin:getProgress() stock = stock + 1 end
function plugin:syncToProgress(xp)
    moves = moves + 1
    rolling.xpointer = xp
    rolling.current_page = xp == fail_target and 1 or doc:getPageFromXPointer(xp)
end

local patch = assert(loadfile("2-go7-cover-sync.lua"))
-- Disable logging during these tests.

setfenv(patch, setmetatable({ io = { open = function() return nil end } }, { __index = _G }))
patch()

local function pull(xp, pct)
    response = { progress = xp, percentage = pct }
    plugin:getProgress(true, true)
end
local function unchanged()
    assert(moves == 0 and rolling.current_page == 20 and rolling.xpointer == "saved")
end

test("valid mid-paragraph pointer stays exact and silent", function()
    pull(mid, 0.61)
    delayed()
    assert(rolling.xpointer == mid and rolling.current_page == 61 and not message and not prompt)
end)
test("invalid heading offset stays in the same node", function()
    pull(node.."9", 0.50)
    delayed()
    assert(rolling.xpointer == node.."0" and rolling.current_page == 50 and not message)
end)
test("matching destination is silent", function()
    pull("saved", 0.20)
    unchanged()
    assert(not message and not prompt)
end)
test("matching pointer on wrong page still moves", function()
    rolling.current_page = 1
    pull("saved", 0.20)
    assert(moves == 1 and rolling.current_page == 20)
end)
test("invalid path never falls through to the cover", function()
    pull("/body/unknown", 0.6)
    unchanged()
    assert(message and not prompt)
end)
test("implausible first page is blocked", function()
    pull("cover", 0.80)
    unchanged()
    assert(message and not prompt)
end)
test("real first page requires confirmation", function()
    pull("cover", 0)
    unchanged()
    prompt.ok_callback()
    delayed()
    assert(rolling.current_page == 1 and not message)
end)
test("paragraph fallback waits for approval", function()
    pull(para.."/text().999", 0.6)
    unchanged()
    prompt.ok_callback()
    assert(rolling.xpointer == para and rolling.current_page == 60)
end)
test("distant heading fallback asks first", function()
    pull(node.."9", 0.1)
    unchanged()
    assert(prompt)
end)
test("stale confirmation cannot undo a page turn", function()
    pull(para.."/text().999", 0.6)
    rolling.current_page, rolling.xpointer = 62, "next_page"
    prompt.ok_callback()
    assert(moves == 0 and rolling.current_page == 62)
end)
test("failed request restores socket settings", function()
    response = "failure"
    plugin:getProgress(true, true)
    unchanged()
    assert(message and timeout.block_timeout == 2 and timeout.total_timeout == 5)
end)
test("missing and out-of-range percentages do not move", function()
    pull(mid, nil)
    pull(mid, -1)
    pull(mid, 1.1)
    unchanged()
end)
test("latest position from this device is ignored", function()
    response = { device = "test-reader", device_id = "local", progress = mid, percentage = 0.61 }
    plugin:getProgress(true, true)
    unchanged()
    assert(message)
end)
test("new pull supersedes pending response", function()
    response = "pending"
    plugin:getProgress(true, true)
    pull(mid, 0.61)
    pending(true, { progress = "saved", percentage = 0.20 })
    assert(moves == 1 and rolling.current_page == 61)
end)
test("closed book ignores pending response", function()
    response = "pending"
    plugin:getProgress(true, true)
    plugin.ui.document = nil
    pending(true, { progress = mid, percentage = 0.61 })
    unchanged()
end)
test("immediate mismatch rolls back", function()
    fail_target = mid
    pull(mid, 0.61)
    assert(moves == 2 and rolling.xpointer == "saved" and rolling.current_page == 20 and message)
end)
test("delayed reset to cover rolls back", function()
    pull(mid, 0.61)
    rolling.current_page = 1
    delayed()
    assert(moves == 2 and rolling.current_page == 20 and message)
end)
test("delayed check respects user navigation", function()
    pull(mid, 0.61)
    rolling.current_page, rolling.xpointer = 1, "cover"
    delayed()
    assert(moves == 1 and rolling.current_page == 1 and not message)
end)
test("automatic pull, PDF and other servers use stock handler", function()
    plugin:getProgress(true, false)
    doc.file = "example.pdf"
    pull(mid, 0.61)
    doc.file, plugin.settings.custom_server = "example.epub", "https://example.org"
    pull(mid, 0.61)
    assert(stock == 3)
    unchanged()
end)
test("remote navigation and rollback suppress user turn tracking", function()
    local sync = plugin.syncToProgress
    function plugin:syncToProgress(xp)
        assert(self.go7_applying)
        sync(self, xp)
    end
    pull(mid, 0.61)
    assert(not plugin.go7_applying and plugin.go7_page == 61)
    rolling.current_page = 1
    delayed()
    assert(not plugin.go7_applying and plugin.go7_page == 20)
    plugin.syncToProgress = sync
end)
test("scroll mode rejects a zero offset away from the cover", function()
    plugin.view.view_mode = "scroll"
    doc.getPosFromXPointer = function() return 0 end
    pull(mid, 0.61)
    unchanged()
    assert(message)
    plugin.view.view_mode = "page"
end)
test("a closing document invalidates a delayed check", function()
    pull(mid, 0.61)
    plugin.go7_closed = true
    rolling.current_page = 1
    delayed()
    assert(moves == 1)
    plugin.go7_closed = nil
end)
test("wrong document cannot move the reader", function()
    response = { document="other", progress=mid, percentage=0.61 }
    plugin:getProgress(true, true)
    unchanged()
    assert(message)
end)
print("1.." .. tests)
