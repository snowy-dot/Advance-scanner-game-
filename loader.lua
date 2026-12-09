--!nocheck
-- ==============================================================
--  PHANTOM SCANNER v20.0 — RAYFIELD GEN2 NATIVE PROGRESS
--  Gen2 loader: https://sirius.menu/gen2
--  All UI via Rayfield. Progress via Tab:CreateProgress.
-- ==============================================================

getgenv().PHANTOM_VERSION = "20.0"

local Players            = game:GetService("Players")
local RunService         = game:GetService("RunService")
local HttpService        = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local WorkspaceSvc       = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
local unpack = table.unpack or unpack

-- ============== EXEC FUNCS ==============

local function gf(name)
    local ok, fn = pcall(function() return getgenv()[name] end)
    if ok and type(fn) == "function" then return fn end
    return _G[name]
end

local getsrc            = gf("getsrc")
local decompile         = gf("decompile")
local getscriptbytecode = gf("getscriptbytecode")
local writefile         = gf("writefile")
local setclipboard      = gf("setclipboard")
local identifyexecutor  = gf("identifyexecutor")
local hookmetamethod    = gf("hookmetamethod")
local getrawmetatable   = gf("getrawmetatable")
local setreadonly       = gf("setreadonly")
local getnamecallmethod = gf("getnamecallmethod")
local getscripts        = gf("getscripts")
local getloadedModules  = gf("getloadedModules")
local getrunningScripts = gf("getrunningScripts")
local getgc             = gf("getgc")
local hookfunction      = gf("hookfunction")
local getsenv           = gf("getsenv")
local debuginfo         = debug and debug.info

-- ============== IDENTITY ==============

local GameName = "UnknownGame"
pcall(function()
    local info = MarketplaceService:GetProductInfo(game.PlaceId)
    if info and info.Name and info.Name ~= "" then GameName = info.Name end
end)
local PlaceId = game.PlaceId
local executorInfo = "Unknown"
pcall(function()
    local n, v = identifyexecutor()
    executorInfo = tostring(n) .. (v and (" v" .. tostring(v)) or "")
end)

local function sanitize(s) return tostring(s):gsub("[^%w%-_]", "_"):sub(1, 50) end
local safeGameName = sanitize(GameName)
local timestamp = os.time()
local TXT_FILE = safeGameName .. "_" .. tostring(PlaceId) .. ".txt"
local JSON_FILE = safeGameName .. "_" .. tostring(PlaceId) .. ".json"
local CSV_FILE = safeGameName .. "_" .. tostring(PlaceId) .. ".csv"

local SAVED_TXT, SAVED_JSON, SAVED_CSV

local function saveFile(content, filename)
    if not writefile then return nil end
    local ok = pcall(function() writefile(filename, content) end)
    if ok then return filename end
    local alt = filename:gsub("%.[^%.]+$", "_" .. timestamp .. "%0")
    local ok2 = pcall(function() writefile(alt, content) end)
    if ok2 then return alt end
    return nil
end

-- ============== CONFIG ==============

local CFG = {
    frameBudgetMS=8, maxInstances=5000000, decompRetries=2,
    saveBytecode=true, maxBytecodeDump=50000, maxSourceChars=500000,
    scanCoreGui=true, scanBackpack=true, useExecDiscovery=true,
    yieldChunk=10, maxScripts=0, skipWorkspace=false, wsDepthLimit=5,
    useGcWalk=true, gcFunctionCap=5000, useEnvDump=true,
    filterGarbage=true, parallelDecompile=true, parallelCap=4,
    inferRemoteArgs=true, saveJson=true, saveCsv=true,
    autoScan=false, autoDecompile=false, useWatcher=false,
    extractStrings=true, useDiff=true,
}

-- ============== STATE ==============

local State = {
    results={}, hashes={},
    remotes={events={}, functions={}, bindables={}, bindableFuncs={}},
    objects={prompts={}, clickDetectors={}, humanoids={}, spawns={}, values={}, players={}, tools={}},
    assets={sounds={}, animations={}},
    acDetections={}, bdDetections={}, webhookHits={}, requireMap={},
    obfuscators={}, remoteArgPatterns={}, envDumps={}, gcFunctions={},
    strings={},
    scriptTypes={Script=0, LocalScript=0, ModuleScript=0, CoreScript=0, Dynamic=0, GCFunction=0},
    stats={total=0, source=0, bytecode=0, needDecomp=0, failed=0, deduped=0,
        instancesWalked=0, containersFailed=0, execDiscovered=0, gcDiscovered=0,
        envDumped=0, garbageFiltered=0, obfuscated=0, stringsExtracted=0,
        diffAdded=0, diffRemoved=0},
    scanning=false, cancelRequested=false,
    lastScan=nil, lastFingerprint=nil, lastGenre=nil,
    lastExport=nil, lastJson=nil, lastCsv=nil,
    lastScanPaths={},
    scriptFilter="",
    watcher={enabled=false, queue={}, conn=nil},
    targetRemote=nil,
}

-- ============== PROGRESS (RAYFIELD GEN2 NATIVE) ==============

local Progress = {
    handle=nil, value=0, stage="idle",
    weights={walk=18, exec=4, gc=6, sources=32, decompile=15, env=5, security=5, infer=5, analyze=5, export=5},
    order={"walk","exec","gc","sources","decompile","env","security","infer","analyze","export"},
    bases={},
}

function Progress.init(tab)
    local acc = 0
    for _, k in ipairs(Progress.order) do
        Progress.bases[k] = acc
        acc = acc + Progress.weights[k]
    end
    local ok, h = pcall(function()
        return tab:AddProgress({
            Title = "Scan Progress",
            Description = "Idle — run a scan",
            Min = 0, Max = 100, Default = 0,
        })
    end)
    if ok then Progress.handle = h end
end

function Progress.reset()
    Progress.value = 0
    Progress.stage = "starting"
    if Progress.handle then
        pcall(function()
            Progress.handle:Set(0)
            Progress.handle:SetText("0% — starting")
        end)
    end
end

function Progress.set(key, frac, label)
    local base = Progress.bases[key] or 0
    local w = Progress.weights[key] or 0
    local v = math.clamp(base + w * math.clamp(frac or 0, 0, 1), 0, 100)
    Progress.value = v
    if label then Progress.stage = label end
    if Progress.handle then
        pcall(function()
            Progress.handle:Set(v)
            Progress.handle:SetText(string.format("%d%% — %s", math.floor(v + 0.5), Progress.stage))
        end)
    end
end

function Progress.done(msg)
    Progress.value = 100
    Progress.stage = msg or "done"
    if Progress.handle then
        pcall(function()
            Progress.handle:Set(100)
            Progress.handle:SetText("100% — " .. (msg or "done"))
        end)
    end
end

function Progress.fail(msg)
    if Progress.handle then
        pcall(function()
            Progress.handle:SetText("FAILED — " .. tostring(msg):sub(1, 80))
        end)
    end
end

-- ============== RAYFIELD GEN2 ADAPTER ==============

local UI
local currentWindow
local usingLib = "none"

local function loadRayfield()
    local urls = {
        "https://sirius.menu/gen2",
        "https://sirius.menu/rayfield",
    }
    for _, url in ipairs(urls) do
        local ok, src = pcall(function() return game:HttpGet(url) end)
        if ok and src and #src > 1000 then
            local ok2, lib = pcall(function() return loadstring(src)() end)
            if ok2 and lib and lib.CreateWindow then
                print("[Phantom UI] Rayfield loaded from " .. url)
                return lib
            end
        end
    end
    return nil
end

local function makeAdapter(lib)
    local Shim = {}
    local isGen2 = true

    function Shim:MakeWindow(opts)
        local ok, w = pcall(function()
            return lib:CreateWindow({
                name = opts.Title or "Phantom",
                subtitle = opts.Author or "",
                sidebarLayout = true,
                configuration = { autoSave = false, autoLoad = false },
            })
        end)
        if not ok or not w then
            -- old Rayfield fallback
            isGen2 = false
            w = lib:CreateWindow({
                Name = opts.Title or "Phantom",
                LoadingTitle = opts.Title or "Phantom",
                LoadingSubtitle = opts.Author or "",
                ConfigurationSaving = { Enabled = false },
                KeySystem = false,
            })
        end
        currentWindow = w
        return w
    end

    function Shim:Notify(o)
        if not currentWindow then return end
        if isGen2 then
            pcall(function()
                currentWindow:Notify({
                    title = o.Title or "",
                    content = o.Content or "",
                    duration = o.Time or 4,
                })
            end)
        else
            pcall(function()
                currentWindow:Notify({
                    Title = o.Title or "",
                    Content = o.Content or "",
                    Duration = o.Time or 4,
                })
            end)
        end
    end

    function Shim:Init() pcall(function() lib:Init() end) end
    function Shim:Destroy()
        pcall(function()
            if currentWindow and currentWindow.Destroy then currentWindow:Destroy() end
            if lib.Destroy then lib:Destroy() end
        end)
    end

    -- Wrap tab
    function Shim.WrapTab(tab)
        local W = {}
        function W:AddParagraph(o)
            local text = o.Description or ""
            local h
            if isGen2 then
                local ok, r = pcall(function() return tab:CreateText({ name = o.Title or "", text = text }) end)
                if ok then h = r end
            else
                local ok, r = pcall(function() return tab:CreateParagraph({ Title = o.Title or "", Content = text }) end)
                if ok then h = r end
            end
            return {
                Set = function(_, v)
                    if not h then return end
                    pcall(function()
                        if isGen2 then
                            h:Set(v.Description or "")
                            if v.Title and h.SetTitle then h:SetTitle(v.Title) end
                        else
                            h:Set({ Title = v.Title or "", Content = v.Description or "" })
                        end
                    end)
                end,
            }
        end
        function W:AddSection(o)
            if isGen2 then
                pcall(function() tab:CreateSection({ name = o.Title or "" }) end)
            else
                pcall(function() tab:CreateSection(o.Title or "") end)
            end
            if o.Description and o.Description ~= "" then
                self:AddParagraph({ Title = "", Description = o.Description })
            end
        end
        function W:AddButton(o)
            if isGen2 then
                pcall(function() tab:CreateButton({ name = o.Title, callback = o.Callback }) end)
            else
                pcall(function() tab:CreateButton({ Name = o.Title, Callback = o.Callback }) end)
            end
        end
        function W:AddToggle(o)
            if isGen2 then
                pcall(function() tab:CreateToggle({ name = o.Title, value = o.Default or false, callback = o.Callback }) end)
            else
                pcall(function() tab:CreateToggle({ Name = o.Title, CurrentValue = o.Default or false, Callback = o.Callback }) end)
            end
        end
        function W:AddSlider(o)
            if isGen2 then
                pcall(function()
                    tab:CreateSlider({
                        name = o.Title, range = { o.Min, o.Max }, value = o.Default,
                        callback = function(v) if o.Callback then o.Callback(v) end end,
                    })
                end)
            else
                pcall(function()
                    tab:CreateSlider({
                        Name = o.Title, Range = { o.Min, o.Max }, Increment = 1,
                        CurrentValue = o.Default, Callback = o.Callback,
                    })
                end)
            end
        end
        function W:AddDropdown(o)
            local list = o.Values or {}
            local default = o.Default or list[1]
            local h
            if isGen2 then
                local ok, r = pcall(function()
                    return tab:CreateDropdown({
                        name = o.Title, options = list, value = default,
                        callback = function(v) if o.Callback then o.Callback(v) end end,
                    })
                end)
                if ok then h = r end
            else
                local ok, r = pcall(function()
                    return tab:CreateDropdown({
                        Name = o.Title, Options = list, CurrentOption = default,
                        Callback = o.Callback,
                    })
                end)
                if ok then h = r end
            end
            return {
                Refresh = function(_, newList)
                    if h and h.Refresh then pcall(function() h:Refresh(newList) end) end
                end,
                Set = function(_, v)
                    if h and h.Set then pcall(function() h:Set(v) end) end
                end,
            }
        end
        function W:AddInput(o)
            if isGen2 then
                pcall(function()
                    tab:CreateInput({
                        name = o.Title, value = o.Default or "",
                        placeholder = o.Placeholder or "", callback = o.Callback,
                    })
                end)
            else
                pcall(function()
                    tab:CreateInput({
                        Name = o.Title, CurrentValue = o.Default or "",
                        PlaceholderText = o.Placeholder or "", Callback = o.Callback,
                    })
                end)
            end
        end
        function W:AddProgress(o)
            local h
            if isGen2 then
                local ok, r = pcall(function()
                    return tab:CreateProgress({
                        name = o.Title or "Progress",
                        description = o.Description or "",
                        range = { o.Min or 0, o.Max or 100 },
                        value = o.Default or o.Min or 0,
                    })
                end)
                if ok then h = r end
            end
            if not h then return nil end
            -- ensure SetText exists
            if not h.SetText then
                return { Set = function(_, v) pcall(function() h:Set(v) end) end }
            end
            return h
        end
        return W
    end

    function Shim:MakeTab(o)
        if isGen2 then
            local tab = currentWindow:CreateTab({ name = o.Title, icon = o.Icon })
            return Shim.WrapTab(tab)
        else
            local tab = currentWindow:CreateTab(o.Title, o.Icon)
            return Shim.WrapTab(tab)
        end
    end

    return Shim
end

local function makeFallback()
    -- minimal custom fallback only if Rayfield cannot load
    local UIS = game:GetService("UserInputService")
    local parent
    pcall(function() parent = game:GetService("CoreGui") end)
    if not parent then parent = LocalPlayer:WaitForChild("PlayerGui") end
    local sg = Instance.new("ScreenGui")
    sg.Name = "Phantom_v20_fallback"
    sg.ResetOnSpawn = false
    sg.Parent = parent

    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(0, 540, 0, 460)
    frame.Position = UDim2.new(0, 20, 0, 20)
    frame.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
    frame.Parent = sg
    local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, 8) c.Parent = frame

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, 0, 0, 32)
    title.BackgroundColor3 = Color3.fromRGB(12, 12, 18)
    title.Text = "  Phantom v20 (fallback)"
    title.TextColor3 = Color3.fromRGB(220, 210, 255)
    title.Font = Enum.Font.SourceSansBold
    title.TextSize = 15
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Parent = frame

    local tabBar = Instance.new("Frame")
    tabBar.Position = UDim2.new(0, 0, 0, 32)
    tabBar.Size = UDim2.new(1, 0, 0, 28)
    tabBar.BackgroundColor3 = Color3.fromRGB(14, 14, 20)
    tabBar.Parent = frame
    local hl = Instance.new("UIListLayout")
    hl.FillDirection = Enum.FillDirection.Horizontal
    hl.Padding = UDim.new(0, 2)
    hl.Parent = tabBar

    local content = Instance.new("ScrollingFrame")
    content.Position = UDim2.new(0, 8, 0, 68)
    content.Size = UDim2.new(1, -16, 1, -76)
    content.BackgroundTransparency = 1
    content.ScrollBarThickness = 4
    content.AutomaticCanvasSize = Enum.AutomaticSize.Y
    content.Parent = frame

    local tabs, buttons = {}, {}
    local function show(name)
        for _, t in ipairs(tabs) do t.frame.Visible = t.name == name end
        for _, b in ipairs(buttons) do
            b.BackgroundColor3 = b.Name == name and Color3.fromRGB(70, 90, 130) or Color3.fromRGB(36, 36, 44)
        end
    end

    local function control(h)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(1, 0, 0, h or 28)
        b.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
        b.TextColor3 = Color3.fromRGB(240, 240, 250)
        b.Font = Enum.Font.SourceSans
        b.TextSize = 13
        b.Parent = content
        local cc = Instance.new("UICorner") cc.CornerRadius = UDim.new(0, 4) cc.Parent = b
        return b
    end

    local Shim = {}
    function Shim:MakeWindow() return self end
    function Shim:MakeTab(o)
        local tb = Instance.new("TextButton")
        tb.Name = o.Title
        tb.Size = UDim2.new(0, 80, 1, 0)
        tb.BackgroundColor3 = Color3.fromRGB(36, 36, 44)
        tb.TextColor3 = Color3.fromRGB(220, 220, 230)
        tb.Font = Enum.Font.SourceSans
        tb.TextSize = 11
        tb.Text = o.Title
        tb.Parent = tabBar
        tb.MouseButton1Click:Connect(function() show(o.Title) end)
        table.insert(buttons, tb)

        local tf = Instance.new("Frame")
        tf.Size = UDim2.new(1, 0, 1, 0)
        tf.BackgroundTransparency = 1
        tf.Visible = false
        tf.Parent = content
        local l = Instance.new("UIListLayout")
        l.Padding = UDim.new(0, 4)
        l.Parent = tf
        local tab = {name = o.Title, frame = tf}

        function tab:AddParagraph(p)
            local lbl = Instance.new("TextLabel")
            lbl.Size = UDim2.new(1, 0, 0, 32)
            lbl.BackgroundTransparency = 1
            lbl.TextColor3 = Color3.fromRGB(200, 200, 220)
            lbl.Font = Enum.Font.SourceSans
            lbl.TextSize = 12
            lbl.TextWrapped = true
            lbl.TextXAlignment = Enum.TextXAlignment.Left
            lbl.Text = (p.Title or "") .. (p.Description and (": " .. p.Description) or "")
            lbl.Parent = tf
            return { Set = function(_, v) lbl.Text = (v.Title or "") .. (v.Description and (": " .. v.Description) or "") end }
        end
        function tab:AddSection(s)
            local lbl = Instance.new("TextLabel")
            lbl.Size = UDim2.new(1, 0, 0, 22)
            lbl.BackgroundColor3 = Color3.fromRGB(30, 30, 38)
            lbl.TextColor3 = Color3.fromRGB(255, 200, 100)
            lbl.Font = Enum.Font.SourceSansBold
            lbl.TextSize = 13
            lbl.TextXAlignment = Enum.TextXAlignment.Left
            lbl.Text = "  " .. (s.Title or "")
            lbl.Parent = tf
        end
        function tab:AddButton(b)
            local x = control(28)
            x.Text = b.Title
            x.MouseButton1Click:Connect(function() b.Callback() end)
        end
        function tab:AddToggle(t)
            local state = t.Default or false
            local x = control(28)
            local function refresh()
                x.Text = t.Title .. ": " .. (state and "ON" or "OFF")
                x.BackgroundColor3 = state and Color3.fromRGB(40, 100, 60) or Color3.fromRGB(38, 38, 46)
            end
            refresh()
            x.MouseButton1Click:Connect(function()
                state = not state
                refresh()
                t.Callback(state)
            end)
        end
        function tab:AddSlider(s)
            local vals = {}
            local step = (s.Max - s.Min) / 10
            for i = 0, 10 do vals[i + 1] = math.floor(s.Min + step * i) end
            local idx = 1
            for i, v in ipairs(vals) do if v >= s.Default then idx = i break end end
            local x = control(28)
            local function refresh() x.Text = s.Title .. ": " .. tostring(vals[idx]) end
            refresh()
            x.MouseButton1Click:Connect(function()
                idx = idx % #vals + 1
                refresh()
                s.Callback(vals[idx])
            end)
        end
        function tab:AddDropdown(d)
            local opts = d.Values or {"(none)"}
            local sel = d.Default or opts[1]
            local x = control(28)
            local function refresh() x.Text = (d.Title or "") .. ": " .. tostring(sel):sub(1, 40) end
            refresh()
            x.MouseButton1Click:Connect(function()
                local i = table.find(opts, sel) or 0
                i = i % #opts + 1
                sel = opts[i]
                refresh()
                d.Callback(sel)
            end)
            return {
                Refresh = function(_, list)
                    opts = list or opts
                    sel = opts[1]
                    refresh()
                end,
            }
        end
        function tab:AddInput(i)
            local box = Instance.new("TextBox")
            box.Size = UDim2.new(1, 0, 0, 28)
            box.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
            box.TextColor3 = Color3.fromRGB(245, 245, 250)
            box.PlaceholderText = i.Placeholder or ""
            box.Text = i.Default or ""
            box.Parent = tf
            local cc = Instance.new("UICorner") cc.CornerRadius = UDim.new(0, 4) cc.Parent = box
            box.FocusLost:Connect(function() i.Callback(box.Text) end)
        end
        function tab:AddProgress(p)
            local holder = Instance.new("Frame")
            holder.Size = UDim2.new(1, 0, 0, 46)
            holder.BackgroundColor3 = Color3.fromRGB(28, 28, 36)
            holder.Parent = tf
            local cc = Instance.new("UICorner") cc.CornerRadius = UDim.new(0, 4) cc.Parent = holder
            local label = Instance.new("TextLabel")
            label.Size = UDim2.new(1, -12, 0, 18)
            label.Position = UDim2.new(0, 6, 0, 2)
            label.BackgroundTransparency = 1
            label.TextColor3 = Color3.fromRGB(220, 220, 235)
            label.Font = Enum.Font.SourceSansBold
            label.TextSize = 12
            label.TextXAlignment = Enum.TextXAlignment.Left
            label.Text = p.Title or "Progress"
            label.Parent = holder
            local track = Instance.new("Frame")
            track.Size = UDim2.new(1, -12, 0, 8)
            track.Position = UDim2.new(0, 6, 0, 26)
            track.BackgroundColor3 = Color3.fromRGB(44, 44, 54)
            track.Parent = holder
            local tc = Instance.new("UICorner") tc.CornerRadius = UDim.new(0, 4) tc.Parent = track
            local fill = Instance.new("Frame")
            fill.Size = UDim2.new(0, 0, 1, 0)
            fill.BackgroundColor3 = Color3.fromRGB(120, 160, 255)
            fill.Parent = track
            local fc = Instance.new("UICorner") fc.CornerRadius = UDim.new(0, 4) fc.Parent = fill
            local function setText(t) label.Text = t end
            return {
                Set = function(_, v)
                    local pct = math.clamp((v - (p.Min or 0)) / ((p.Max or 100) - (p.Min or 0)), 0, 1)
                    fill.Size = UDim2.new(pct, 0, 1, 0)
                end,
                SetText = function(_, t) setText(t) end,
            }
        end
        table.insert(tabs, tab)
        if #tabs == 1 then show(tab.name) end
        return tab
    end
    function Shim:Notify(o)
        print("[Phantom] " .. tostring(o.Title) .. ": " .. tostring(o.Content))
    end
    function Shim:Init() end
    function Shim:Destroy() pcall(function() sg:Destroy() end) end
    return Shim
end

do
    local lib = loadRayfield()
    if lib then
        UI = makeAdapter(lib)
        usingLib = "rayfield-gen2"
    else
        warn("[Phantom UI] Rayfield unreachable — using minimal fallback")
        UI = makeFallback()
        usingLib = "fallback"
    end
end

-- ============== HELPERS ==============

local function quickHash(s)
    if not s then return "nil" end
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 0x100000000 end
    return string.format("%08x", h)
end

local function isGarbage(src)
    if not src or #src < 20 then return true end
    local n = math.min(#src, 500)
    local printable = 0
    for i = 1, n do
        local b = src:byte(i)
        if (b >= 32 and b < 127) or b == 9 or b == 10 or b == 13 then printable = printable + 1 end
    end
    return printable / n < 0.7
end

local function detectObfuscator(bc)
    if not bc or #bc < 16 then return nil end
    if bc:find("Luraph", 1, true) then return "Luraph" end
    if bc:find("Moonsec", 1, true) then return "Moonsec" end
    if bc:find("IronBrew", 1, true) then return "IronBrew" end
    if bc:find("PSU", 1, true) then return "PSU" end
    if bc:sub(1, 4) == "\x1bLua" and bc:byte(5) and bc:byte(5) > 5 then return "ModifiedLuau" end
    local sample = math.min(#bc, 1024)
    local seen = {}
    local unique = 0
    for i = 1, sample do
        local b = bc:byte(i)
        if not seen[b] then seen[b] = true; unique = unique + 1 end
    end
    if unique > sample * 0.85 then return "HighEntropy" end
    return nil
end

local function classifyRemoteRisk(name)
    local n = tostring(name):lower()
    local danger = {
        "cash","money","coin","gem","token","buy","purchase","spend","sell","trade",
        "damage","hit","kill","health","ban","kick","admin","grant","reward","claim",
        "redeem","gift","upgrade","rebirth","prestige","currency","robux","purchase",
        "delete","remove","wipe","reset","give","set",
    }
    local safe = {
        "get","fetch","request","info","data","ping","chat","message","emote",
        "music","sound","camera","view","ui","open","close","toggle","notify",
    }
    for _, k in ipairs(danger) do if n:find(k, 1, true) then return "DANGER" end end
    for _, k in ipairs(safe) do if n:find(k, 1, true) then return "SAFE" end end
    return "SUSPICIOUS"
end

local function extractStrings(src)
    local out, seen = {}, {}
    for s in src:gmatch("\"([^\"\\]*(?:\\.[^\"\\]*)*)\"") do
        if #s >= 4 and #s <= 200 and not seen[s] then
            seen[s] = true
            out[#out + 1] = s
            if #out >= 80 then break end
        end
    end
    for s in src:gmatch("'([^'\\]*(?:\\.[^'\\]*)*)'") do
        if #s >= 4 and #s <= 200 and not seen[s] then
            seen[s] = true
            out[#out + 1] = s
            if #out >= 80 then break end
        end
    end
    return out
end

local function pathContains(path, filter)
    if filter == "" then return true end
    return tostring(path):lower():find(filter:lower(), 1, true) ~= nil
end

-- ============== CONTAINERS ==============

local function getContainers()
    local list = {}
    local function add(svc)
        pcall(function()
            local s = game:GetService(svc)
            if s then list[#list + 1] = s end
        end)
    end
    if not CFG.skipWorkspace then add("Workspace") end
    add("ReplicatedStorage"); add("ReplicatedFirst"); add("StarterGui")
    add("StarterPack"); add("StarterPlayer"); add("Lighting"); add("SoundService")
    add("Teams"); add("Players"); add("RobloxReplicatedStorage")
    pcall(function()
        if LocalPlayer:FindFirstChild("PlayerScripts") then list[#list + 1] = LocalPlayer.PlayerScripts end
    end)
    pcall(function()
        if LocalPlayer:FindFirstChild("PlayerGui") then list[#list + 1] = LocalPlayer.PlayerGui end
    end)
    if CFG.scanBackpack then
        pcall(function()
            if LocalPlayer:FindFirstChild("Backpack") then list[#list + 1] = LocalPlayer.Backpack end
        end)
    end
    if CFG.scanCoreGui then add("CoreGui"); add("CorePackages") end
    return list
end

-- ============== ENTRY ==============

local function classifyScript(cls)
    if cls == "Script" then return "Script" end
    if cls == "LocalScript" then return "LocalScript" end
    if cls == "ModuleScript" then return "ModuleScript" end
    if cls == "CoreScript" then return "CoreScript" end
    if cls == "GCFunction" then return "GCFunction" end
    return "Dynamic"
end

local function addScriptEntry(path, name, className, inst, typeOverride)
    local h = quickHash(path .. "|" .. className)
    if State.hashes[h] then State.stats.deduped = State.stats.deduped + 1; return nil end
    State.hashes[h] = true
    local st = typeOverride or classifyScript(className)
    State.scriptTypes[st] = (State.scriptTypes[st] or 0) + 1
    local r = {
        path=path, name=name, className=className, scriptType=st,
        inst=inst, source="", bytecode="", size=0,
        status="PENDING", obfuscator=nil, strings={},
    }
    State.results[#State.results + 1] = r
    State.stats.total = #State.results
    return r
end

-- ============== WALK ==============

local function unifiedWalk()
    local prevPaths = State.lastScanPaths or {}
    State.results = {}; State.hashes = {}
    State.remotes = {events={}, functions={}, bindables={}, bindableFuncs={}}
    State.objects = {prompts={}, clickDetectors={}, humanoids={}, spawns={}, values={}, players={}, tools={}}
    State.assets = {sounds={}, animations={}}
    State.scriptTypes = {Script=0, LocalScript=0, ModuleScript=0, CoreScript=0, Dynamic=0, GCFunction=0}
    State.stats.instancesWalked = 0
    State.stats.containersFailed = 0
    State.stats.total = 0
    State.stats.execDiscovered = 0
    State.stats.gcDiscovered = 0
    State.stats.stringsExtracted = 0
    State.stats.diffAdded = 0
    State.stats.diffRemoved = 0

    local remoteHash, valueHash, objHash = {}, {}, {}
    local budget = CFG.frameBudgetMS / 1000
    local frame = os.clock()
    local yieldCount = 0
    local function maybeYield()
        yieldCount = yieldCount + 1
        if yieldCount >= CFG.yieldChunk or (os.clock() - frame) >= budget then
            task.wait()
            frame = os.clock()
            yieldCount = 0
        end
    end

    local containers = getContainers()
    local ws = WorkspaceSvc

    for ci, container in ipairs(containers) do
        if not State.scanning or State.cancelRequested then break end
        Progress.set("walk", (ci - 1) / #containers, "Walking " .. container.Name)
        local isWs = container == ws
        local ok, err = pcall(function()
            local stack = {{node=container, depth=0}}
            while #stack > 0 do
                if not State.scanning or State.cancelRequested then return end
                if State.stats.instancesWalked >= CFG.maxInstances then return end
                local item = table.remove(stack)
                local node, depth = item.node, item.depth
                if isWs and CFG.wsDepthLimit > 0 and depth >= CFG.wsDepthLimit then
                    maybeYield()
                else
                    local got, children = pcall(node.GetChildren, node)
                    if got then
                        for _, inst in ipairs(children) do
                            State.stats.instancesWalked = State.stats.instancesWalked + 1
                            local cls = inst.ClassName
                            if cls == "LocalScript" or cls == "Script" or cls == "ModuleScript" or cls == "CoreScript" then
                                stack[#stack + 1] = {node=inst, depth=depth+1}
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP then addScriptEntry(p, inst.Name, cls, inst) end
                            elseif cls == "RemoteEvent" or cls == "RemoteFunction" then
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP and not remoteHash[p] then
                                    remoteHash[p] = true
                                    local bucket = cls == "RemoteEvent" and State.remotes.events or State.remotes.functions
                                    bucket[#bucket + 1] = {
                                        path=p, name=inst.Name, inst=inst,
                                        risk=classifyRemoteRisk(inst.Name),
                                    }
                                end
                            elseif cls == "BindableEvent" or cls == "BindableFunction" then
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP and not remoteHash[p] then
                                    remoteHash[p] = true
                                    local bucket = cls == "BindableEvent" and State.remotes.bindables or State.remotes.bindableFuncs
                                    bucket[#bucket + 1] = {path=p, name=inst.Name}
                                end
                            elseif cls == "ProximityPrompt" then
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP and not objHash[p] then
                                    objHash[p] = true
                                    State.objects.prompts[#State.objects.prompts + 1] = {path=p, name=inst.Name}
                                end
                            elseif cls == "ClickDetector" then
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP and not objHash[p] then
                                    objHash[p] = true
                                    State.objects.clickDetectors[#State.objects.clickDetectors + 1] = {path=p, name=inst.Name}
                                end
                            elseif cls == "SpawnLocation" then
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP and not objHash[p] then
                                    objHash[p] = true
                                    local okPos, pos = pcall(function() return tostring(inst.Position) end)
                                    State.objects.spawns[#State.objects.spawns + 1] = {path=p, pos=okPos and pos or "?"}
                                end
                            elseif cls == "Tool" then
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP and not objHash[p] then
                                    objHash[p] = true
                                    local tip = ""
                                    pcall(function() tip = tostring(inst.ToolTip) end)
                                    State.objects.tools[#State.objects.tools + 1] = {path=p, name=inst.Name, tip=tip}
                                end
                                stack[#stack + 1] = {node=inst, depth=depth+1}
                            elseif cls == "IntValue" or cls == "NumberValue" or cls == "StringValue"
                                or cls == "BoolValue" or cls == "ObjectValue" then
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP and not valueHash[p] then
                                    valueHash[p] = true
                                    local e = {path=p, class=cls}
                                    pcall(function() e.val = tostring(inst.Value):sub(1, 120) end)
                                    State.objects.values[#State.objects.values + 1] = e
                                end
                            elseif cls == "Sound" or cls == "Animation" then
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP and not objHash[p] then
                                    objHash[p] = true
                                    local id = ""
                                    pcall(function() id = tostring(cls == "Sound" and inst.SoundId or inst.AnimationId) end)
                                    local bucket = cls == "Sound" and State.assets.sounds or State.assets.animations
                                    bucket[#bucket + 1] = {path=p, id=id}
                                end
                            elseif cls == "Model" then
                                local plr = Players:GetPlayerFromCharacter(inst)
                                if plr then
                                    local okP, p = pcall(inst.GetFullName, inst)
                                    if okP and not objHash[p] then
                                        objHash[p] = true
                                        local hum = inst:FindFirstChildOfClass("Humanoid")
                                        local root = inst:FindFirstChild("HumanoidRootPart") or inst.PrimaryPart
                                        local pos = "?"
                                        if root then
                                            pcall(function() pos = string.format("%.1f, %.1f, %.1f", root.Position.X, root.Position.Y, root.Position.Z) end)
                                        end
                                        State.objects.players[#State.objects.players + 1] = {
                                            name=plr.Name, displayName=plr.DisplayName, userId=plr.UserId,
                                            path=p, hp=hum and hum.Health or 0, mhp=hum and hum.MaxHealth or 0,
                                            ws=hum and hum.WalkSpeed or 0, pos=pos,
                                        }
                                    end
                                else
                                    local hum = inst:FindFirstChildOfClass("Humanoid")
                                    if hum then
                                        local okP, p = pcall(inst.GetFullName, inst)
                                        if okP and not objHash[p] then
                                            objHash[p] = true
                                            local root = inst:FindFirstChild("HumanoidRootPart") or inst.PrimaryPart
                                            local px, py, pz
                                            if root then pcall(function() px, py, pz = root.Position.X, root.Position.Y, root.Position.Z end) end
                                            State.objects.humanoids[#State.objects.humanoids + 1] = {
                                                path=p, name=inst.Name, hp=hum.Health, mhp=hum.MaxHealth,
                                                ws=hum.WalkSpeed, px=px, py=py, pz=pz,
                                            }
                                        end
                                    end
                                end
                                stack[#stack + 1] = {node=inst, depth=depth+1}
                            else
                                stack[#stack + 1] = {node=inst, depth=depth+1}
                            end
                            maybeYield()
                        end
                    end
                end
            end
        end)
        if not ok then State.stats.containersFailed = State.stats.containersFailed + 1 end
        task.wait()
    end

    State.stats.total = #State.results
    Progress.set("walk", 1, "Walk complete")

    -- diff
    if CFG.useDiff then
        local now = {}
        for _, r in ipairs(State.results) do now[r.path] = true end
        for p in pairs(now) do
            if not prevPaths[p] then State.stats.diffAdded = State.stats.diffAdded + 1 end
        end
        for p in pairs(prevPaths) do
            if not now[p] then State.stats.diffRemoved = State.stats.diffRemoved + 1 end
        end
        State.lastScanPaths = now
    end
end

-- ============== EXEC DISCOVERY ==============

local function discoverExecutorScripts()
    if not CFG.useExecDiscovery then return end
    local before = #State.results
    Progress.set("exec", 0, "Executor discovery")

    if getscripts then
        pcall(function()
            local all = getscripts()
            if type(all) == "table" then
                for i, s in ipairs(all) do
                    if not State.scanning or State.cancelRequested then break end
                    if i % 25 == 0 then
                        task.wait()
                        Progress.set("exec", (i / #all) * 0.5, "getscripts " .. i .. "/" .. #all)
                    end
                    if typeof(s) == "Instance" and (s:IsA("LocalScript") or s:IsA("Script") or s:IsA("ModuleScript") or s.ClassName == "CoreScript") then
                        local okP, p = pcall(s.GetFullName, s)
                        if okP then
                            local inTree = false
                            pcall(function() inTree = s:IsDescendantOf(game) end)
                            addScriptEntry(inTree and p or ("[DYNAMIC] " .. p), s.Name,
                                inTree and s.ClassName or "Dynamic", s)
                        end
                    end
                end
            end
        end)
    end

    if getloadedModules then
        pcall(function()
            local mods = getloadedModules()
            if type(mods) == "table" then
                for i, m in ipairs(mods) do
                    if not State.scanning or State.cancelRequested then break end
                    if i % 25 == 0 then
                        task.wait()
                        Progress.set("exec", 0.5 + (i / #mods) * 0.3, "modules " .. i .. "/" .. #mods)
                    end
                    if typeof(m) == "Instance" then
                        local okP, p = pcall(m.GetFullName, m)
                        if okP then
                            local inTree = false
                            pcall(function() inTree = m:IsDescendantOf(game) end)
                            addScriptEntry(inTree and p or ("[LOADED-MODULE] " .. p), m.Name, m.ClassName, m)
                        end
                    end
                end
            end
        end)
    end

    if getrunningScripts then
        pcall(function()
            local running = getrunningScripts()
            if type(running) ~= "table" then return end
            for i, r in ipairs(running) do
                if not State.scanning or State.cancelRequested then break end
                if i % 25 == 0 then
                    task.wait()
                    Progress.set("exec", 0.8 + (i / #running) * 0.2, "running " .. i .. "/" .. #running)
                end
                if typeof(r) == "Instance" then
                    local okP, p = pcall(r.GetFullName, r)
                    if okP then addScriptEntry("[RUNNING] " .. p, r.Name, r.ClassName, r) end
                elseif type(r) == "thread" then
                    local info = "?"
                    if debuginfo then
                        local ok, v = pcall(debuginfo, r, "s")
                        if ok and v then info = tostring(v) end
                    end
                    local path = "[THREAD] " .. info
                    local h = quickHash(path .. "|GCFunction")
                    if not State.hashes[h] then
                        State.hashes[h] = true
                        local e = {
                            path=path, name="thread", className="GCFunction", scriptType="GCFunction",
                            inst=nil, source="", bytecode="", size=0, status="RUNTIME-THREAD", strings={},
                        }
                        State.results[#State.results + 1] = e
                        State.scriptTypes.GCFunction = State.scriptTypes.GCFunction + 1
                        State.stats.total = #State.results
                    end
                end
            end
        end)
    end

    State.stats.execDiscovered = #State.results - before
    Progress.set("exec", 1, "Executor discovery complete")
end

-- ============== GC WALK ==============

local function gcWalk()
    if not CFG.useGcWalk or not getgc then return end
    local before = #State.results
    local seen, capped = {}, 0
    Progress.set("gc", 0, "getgc()")
    pcall(function()
        local gc = getgc(true) or getgc()
        if type(gc) ~= "table" then return end
        for i, obj in ipairs(gc) do
            if not State.scanning or State.cancelRequested then break end
            if capped >= CFG.gcFunctionCap then break end
            if i % 100 == 0 then
                task.wait()
                Progress.set("gc", math.min(i / #gc, 1), "getgc " .. i .. "/" .. #gc)
            end
            if type(obj) == "function" and debuginfo then
                local ok, src = pcall(debuginfo, obj, "s")
                if ok and src and #src > 0 and not seen[src] then
                    seen[src] = true
                    capped = capped + 1
                    local h = quickHash("gc|" .. src)
                    if not State.hashes[h] then
                        State.hashes[h] = true
                        local e = {
                            path="[GC] " .. src, name="gc-fn", className="GCFunction",
                            scriptType="GCFunction", inst=nil, fn=obj,
                            source="", bytecode="", size=0, status="GC-FUNCTION", strings={},
                        }
                        State.results[#State.results + 1] = e
                        State.scriptTypes.GCFunction = State.scriptTypes.GCFunction + 1
                        State.stats.total = #State.results
                        State.gcFunctions[#State.gcFunctions + 1] = {fn=obj, source=src}
                    end
                end
            end
        end
    end)
    State.stats.gcDiscovered = #State.results - before
    Progress.set("gc", 1, "getgc complete")
end

-- ============== ENV WALK ==============

local function envWalk()
    if not CFG.useEnvDump or not getsenv then return end
    local total = #State.results
    for i, r in ipairs(State.results) do
        if not State.scanning or State.cancelRequested then break end
        if i % 25 == 0 then
            task.wait()
            Progress.set("env", i / total, "env " .. i .. "/" .. total)
        end
        if r.inst and (r.scriptType == "ModuleScript" or r.scriptType == "LocalScript") then
            local ok, env = pcall(getsenv, r.inst)
            if ok and type(env) == "table" then
                local dump, n = {}, 0
                for k, v in pairs(env) do
                    n = n + 1
                    if n > 200 then break end
                    local vt = type(v)
                    dump[tostring(k)] = (vt == "string" or vt == "number" or vt == "boolean")
                        and tostring(v):sub(1, 120) or vt
                end
                r.envDump = dump
                State.stats.envDumped = State.stats.envDumped + 1
            end
        end
    end
    Progress.set("env", 1, "env dump complete")
end

-- ============== SOURCES ==============

local function grabSources()
    State.stats.source = 0; State.stats.bytecode = 0
    State.stats.needDecomp = 0; State.stats.failed = 0
    State.stats.garbageFiltered = 0; State.stats.obfuscated = 0
    State.stats.stringsExtracted = 0
    local total = #State.results

    for i, r in ipairs(State.results) do
        if not State.scanning or State.cancelRequested then break end
        if CFG.maxScripts > 0 and i > CFG.maxScripts then break end
        Progress.set("sources", (i - 1) / total, "sources " .. i .. "/" .. total)

        local inst = r.inst
        if inst and inst.Parent then
            local got = false
            if getsrc then
                local ok, src = pcall(getsrc, inst)
                if ok and type(src) == "string" and #src > 0 then
                    if CFG.filterGarbage and isGarbage(src) then
                        r.status = "GARBAGE"
                        State.stats.garbageFiltered = State.stats.garbageFiltered + 1
                    else
                        r.source = src; r.size = #src; r.status = "SOURCE"
                        State.stats.source = State.stats.source + 1
                        if CFG.extractStrings then
                            r.strings = extractStrings(src)
                            State.stats.stringsExtracted = State.stats.stringsExtracted + #r.strings
                        end
                    end
                    got = true
                end
            end
            if not got and getscriptbytecode then
                local ok, bc = pcall(getscriptbytecode, inst)
                if ok and type(bc) == "string" and #bc > 0 then
                    r.bytecode = bc; r.status = "BYTECODE"
                    State.stats.bytecode = State.stats.bytecode + 1
                    got = true
                    local obf = detectObfuscator(bc)
                    if obf then
                        r.obfuscator = obf
                        State.stats.obfuscated = State.stats.obfuscated + 1
                        State.obfuscators[#State.obfuscators + 1] = {script=r.path, type=obf}
                    end
                end
            end
            if not got then
                r.status = "NODECOMP"
                State.stats.needDecomp = State.stats.needDecomp + 1
            end
        elseif r.status ~= "RUNTIME-THREAD" and r.status ~= "GC-FUNCTION" then
            r.status = "GONE"
            State.stats.failed = State.stats.failed + 1
        end

        if i % 10 == 0 then task.wait() end
    end
    Progress.set("sources", 1, "sources complete")
end

-- ============== DECOMPILE ==============

local function decompileOne(r)
    if not decompile or not r.inst or not r.inst.Parent then return false end
    for _ = 1, CFG.decompRetries do
        local ok, src = pcall(decompile, r.inst)
        if ok and type(src) == "string" and #src > 0 then
            if CFG.filterGarbage and isGarbage(src) then
                r.status = "GARBAGE"
                State.stats.garbageFiltered = State.stats.garbageFiltered + 1
            else
                r.source = src; r.size = #src; r.status = "SOURCE"; r.bytecode = ""
                State.stats.source = State.stats.source + 1
                if CFG.extractStrings then
                    r.strings = extractStrings(src)
                    State.stats.stringsExtracted = State.stats.stringsExtracted + #r.strings
                end
            end
            if State.stats.needDecomp > 0 then
                State.stats.needDecomp = State.stats.needDecomp - 1
            end
            return true
        end
    end
    return false
end

local function decompileAllRemaining()
    local targets = {}
    for _, r in ipairs(State.results) do
        if r.status == "NODECOMP" and r.inst and r.inst.Parent then
            targets[#targets + 1] = r
        end
    end
    if #targets == 0 then Progress.set("decompile", 1, "nothing to decompile"); return end

    local done = 0
    local function step()
        done = done + 1
        Progress.set("decompile", done / #targets, "decompile " .. done .. "/" .. #targets)
    end

    if CFG.parallelDecompile then
        local queue = {}
        for _, t in ipairs(targets) do queue[#queue + 1] = t end
        local active = 0
        local function nextTask()
            if not State.scanning or State.cancelRequested then return end
            if #queue == 0 or active >= CFG.parallelCap then return end
            active = active + 1
            local r = table.remove(queue, 1)
            task.spawn(function()
                if not decompileOne(r) then
                    r.status = "FAILED"
                    State.stats.failed = State.stats.failed + 1
                end
                active = active - 1
                step()
                nextTask()
            end)
        end
        for _ = 1, CFG.parallelCap do nextTask() end
    else
        for _, r in ipairs(targets) do
            if not State.scanning or State.cancelRequested then break end
            if not decompileOne(r) then
                r.status = "FAILED"
                State.stats.failed = State.stats.failed + 1
            end
            step()
            task.wait()
        end
    end
    Progress.set("decompile", 1, "decompile complete")
end

-- ============== SECURITY ==============

local function scanSecurity()
    State.acDetections = {}; State.bdDetections = {}
    State.webhookHits = {}; State.requireMap = {}

    local ac = {
        "anticheat","anti-cheat","exploit","detect","flag","tamper","noclip",
        "speedhack","kick","crash","rejoin","ban","teleport","fly","godmode",
        "infinite jump","walkspeed","jumppower","hipheight","antiexploit",
        "gotchildren","getchildren","fireserver","invokeserver","characteradded",
        "walkonwalls","instantteleport","server sided check","clientcheck",
        "aimbot","esp","wallhack","silentaim","triggerbot",
    }
    local bd = {
        "loadstring(game:httpget","require(","backdoor","getfenv(","setfenv(","getgenv(",
        "loadstring(","httpget(","httpservice:jsondecode","scripts serviced",
        "setclipboard","writefile","readfile","loadfile",
    }
    local wh = {
        "discord.com/api/webhooks","discordapp.com/api/webhooks","webhook",
        "discord.com/api/v9/webhooks","discord.com/api/v10/webhooks",
        "discord.com/api/v11/webhooks","discord.com/api/v12/webhooks",
    }

    local total = #State.results
    for si, r in ipairs(State.results) do
        if not State.scanning or State.cancelRequested then break end
        if si % 10 == 0 then
            task.wait()
            Progress.set("security", si / total, "security " .. si .. "/" .. total)
        end
        if r.source and r.status == "SOURCE" then
            local lineNo = 0
            for line in (r.source .. "\n"):gmatch("(.-)\n") do
                lineNo = lineNo + 1
                local low = line:lower()
                for _, p in ipairs(ac) do
                    if low:find(p, 1, true) then
                        State.acDetections[#State.acDetections + 1] =
                            {script=r.path, line=lineNo, pattern=p, text=line:gsub("^%s+", ""):sub(1, 100)}
                        break
                    end
                end
                for _, p in ipairs(bd) do
                    if low:find(p, 1, true) then
                        State.bdDetections[#State.bdDetections + 1] =
                            {script=r.path, line=lineNo, pattern=p, text=line:gsub("^%s+", ""):sub(1, 100)}
                        break
                    end
                end
                for _, p in ipairs(wh) do
                    if low:find(p, 1, true) then
                        State.webhookHits[#State.webhookHits + 1] =
                            {script=r.path, line=lineNo, pattern=p, text=line:gsub("^%s+", ""):sub(1, 120)}
                        break
                    end
                end
                if low:find("require(", 1, true) then
                    local arg = line:match("require%s*%(%s*(.-)%s*%)") or "?"
                    State.requireMap[#State.requireMap + 1] = {script=r.path, target=arg:sub(1, 80)}
                end
            end
        end
    end
    Progress.set("security", 1, "security complete")
end

-- ============== REMOTE ARG INFERENCE ==============

local function inferRemoteArgs()
    if not CFG.inferRemoteArgs then return end
    State.remoteArgPatterns = {}
    local function extract(text, start)
        local depth, args, buf, started = 0, {}, {}, false
        local i = start
        while i <= #text do
            local c = text:sub(i, i)
            if c == "(" then
                depth = depth + 1
                if depth == 1 then started = true; i = i + 1
                else buf[#buf + 1] = c; i = i + 1 end
            elseif c == ")" then
                depth = depth - 1
                if depth == 0 then
                    local s = table.concat(buf):gsub("^%s+", ""):gsub("%s+$", "")
                    if s ~= "" then args[#args + 1] = s end
                    return args
                end
                buf[#buf + 1] = c; i = i + 1
            elseif c == "," and depth == 1 then
                local s = table.concat(buf):gsub("^%s+", ""):gsub("%s+$", "")
                if s ~= "" then args[#args + 1] = s end
                buf = {}; i = i + 1
            else
                if started then buf[#buf + 1] = c end
                i = i + 1
            end
        end
        return args
    end

    local total = #State.results
    for si, r in ipairs(State.results) do
        if not State.scanning or State.cancelRequested then break end
        if si % 20 == 0 then
            task.wait()
            Progress.set("infer", si / total, "infer " .. si .. "/" .. total)
        end
        if r.source and r.status == "SOURCE" then
            local pos = 1
            while true do
                local fs = r.source:find(":FireServer%s*%(", pos)
                local is = r.source:find(":InvokeServer%s*%(", pos)
                local start, method
                if fs and (not is or fs < is) then
                    start, method = fs, "FireServer"
                    pos = fs + #":FireServer"
                elseif is then
                    start, method = is, "InvokeServer"
                    pos = is + #":InvokeServer"
                else
                    break
                end
                local paren = r.source:find("%(", start)
                if paren then
                    local args = extract(r.source, paren)
                    local before = r.source:sub(math.max(1, start - 200), start - 1)
                    local recv = before:match("([%w_%.]+)%s*$") or "?"
                    State.remoteArgPatterns[#State.remoteArgPatterns + 1] = {
                        script=r.path, method=method, receiver=recv,
                        args=args, argCount=#args,
                    }
                    pos = paren
                end
            end
        end
    end
    Progress.set("infer", 1, "inference complete")
end

-- ============== GENRE ==============

local function detectGenre()
    local corpus = {}
    for _, e in ipairs(State.remotes.events) do corpus[#corpus + 1] = e.path:lower() end
    for _, f in ipairs(State.remotes.functions) do corpus[#corpus + 1] = f.path:lower() end
    for _, v in ipairs(State.objects.values) do corpus[#corpus + 1] = v.path:lower() end
    local text = table.concat(corpus, " ")
    local function count(kws)
        local n = 0
        for _, k in ipairs(kws) do
            local _, c = text:gsub(k, "")
            n = n + c
        end
        return n
    end
    local genres = {
        {name="Tycoon / Simulator", kws={"tycoon","dropper","collector","rebirth","prestige","autofarm","upgrade","factory","cash","income","plot"},
            advice={"currency/income remotes are the target","rebirth/upgrade remotes often thin","auto-farm = loop collect remote"}},
        {name="Tower / Obby", kws={"obby","stage","checkpoint","tower","parkour","killbrick","jumps","floor"},
            advice={"checkpoint remotes = skip-to-stage","killbricks client-editable visually","stage values replicated"}},
        {name="Horror / Survival", kws={"monster","jumpscare","night","survive","hide","escape","spawnmonster","chase","scary","demon"},
            advice={"ESP on monsters is main weapon","door/escape remotes validate items","monster paths may replicate"}},
        {name="Shooter / Fighting", kws={"gun","shoot","damage","bullet","weapon","reload","ammo","health","kill","hit","sword","attack","combat"},
            advice={"hit/damage remotes ALWAYS validated","weapon data often client-side","ESP + name tags safe"}},
        {name="Roleplay / Social", kws={"house","furniture","job","work","roleplay","adopt","family","money","buy","shop","vehicle","car","eat","perk","skin"},
            advice={"job/work remotes replicate real actions","vehicle remotes often simple args","building remotes validate ownership"}},
        {name="Racing / Vehicle", kws={"car","vehicle","race","speed","drive","engine","wheel","crush","drift","chassis","seat"},
            advice={"vehicle physics client-predicted","race checkpoints distance-validated","vehicle stats replicated"}},
        {name="Clicker / Incremental", kws={"click","tap","mult","multiplier","pet","egg","hatch","clicks","cps","energy"},
            advice={"click remotes are core loop","pet hatch validates currency","multiplier values client-visible"}},
        {name="Social Hangout", kws={"emote","music","boombox","radio","avatar","vip","social","chat","dance"},
            advice={"mostly client-visual surface","few exploit targets","boombox remotes sometimes accept any id"}},
        {name="Strategy / Building", kws={"build","place","construct","tile","grid","unit","army","war","resource","gather"},
            advice={"placement remotes validate terrain","unit move/attack are loop","resource values client-visible"}},
        {name="Adventure / RPG", kws={"quest","npc","dialogue","level","xp","skill","magic","spell","inventory","loot","dungeon"},
            advice={"quest remotes validate progress","loot/drop may be client-replicated","skill cooldowns client-side"}},
    }
    local best, score = nil, 0
    for _, g in ipairs(genres) do
        local s = count(g.kws)
        if s > score then best, score = g, s end
    end
    if best and score >= 3 then
        return {name=best.name, confidence=math.min(95, 40 + score * 2), advice=best.advice}
    end
    return {name="Unclassified / Hybrid", confidence=30,
        advice={"no strong genre signature","run traffic capture to discover loop"}}
end

-- ============== FINGERPRINT ==============

local function analyzeFingerprint()
    local fp = {
        tier="TIER 1", tierName="client-authoritative", confidence=75,
        signals={}, risks={}, recommendations={},
        clientAuthSignals=0, serverAuthSignals=0, obfuscationScore=0, stateCount=0,
    }
    local pats = {"cash","coin","money","gem","token","point","score","level","xp",
        "health","ammo","inventory","gold","credit","wins","currency"}
    local stateCount = 0
    for _, v in ipairs(State.objects.values) do
        local low = v.path:lower()
        for _, p in ipairs(pats) do
            if low:find(p, 1, true) then stateCount = stateCount + 1; break end
        end
    end
    fp.stateCount = stateCount

    local totalLen, totalR, short = 0, 0, 0
    for _, e in ipairs(State.remotes.events) do
        totalLen = totalLen + #e.name; totalR = totalR + 1
        if #e.name <= 3 then short = short + 1 end
    end
    if totalR > 0 then
        local avg = totalLen / totalR
        if avg < 4 or short / totalR > 0.3 then
            fp.obfuscationScore = fp.obfuscationScore + 2
            fp.signals[#fp.signals + 1] = string.format("obfuscated remote naming (avg %.1f)", avg)
            fp.risks[#fp.risks + 1] = "PROFESSIONAL CODEBASE — assume all validated"
        else
            fp.signals[#fp.signals + 1] = string.format("descriptive remote naming (avg %.1f)", avg)
            fp.clientAuthSignals = fp.clientAuthSignals + 1
        end
    end

    local total = State.stats.source + State.stats.bytecode + State.stats.needDecomp + State.stats.failed
    local ratio = total > 0 and State.stats.source / total or 0
    if ratio > 0.7 then
        fp.clientAuthSignals = fp.clientAuthSignals + 2
        fp.signals[#fp.signals + 1] = string.format("high source visibility (%.0f%%)", ratio * 100)
    elseif ratio < 0.3 and total > 0 then
        fp.serverAuthSignals = fp.serverAuthSignals + 3
        fp.signals[#fp.signals + 1] = string.format("low source visibility (%.0f%%)", ratio * 100)
    end

    if stateCount > 20 and ratio >= 0.3 then
        fp.clientAuthSignals = fp.clientAuthSignals + 2
        fp.signals[#fp.signals + 1] = stateCount .. " state values client-visible"
    end
    if #State.webhookHits > 0 then
        fp.risks[#fp.risks + 1] = "GAME LOGS TO DISCORD WEBHOOKS"
        fp.serverAuthSignals = fp.serverAuthSignals + 1
    end
    if #State.acDetections > 20 then
        fp.serverAuthSignals = fp.serverAuthSignals + 2
        fp.signals[#fp.signals + 1] = #State.acDetections .. " AC pattern hits"
        fp.risks[#fp.risks + 1] = "STRONG AC — expect validation"
    elseif #State.acDetections > 0 then
        fp.signals[#fp.signals + 1] = #State.acDetections .. " AC hits (mild)"
    end
    if #State.bdDetections > 0 then fp.risks[#fp.risks + 1] = "BACKDOOR PATTERNS" end
    if State.scriptTypes.CoreScript > 0 then
        fp.signals[#fp.signals + 1] = State.scriptTypes.CoreScript .. " CoreScripts"
    end
    if State.scriptTypes.Dynamic > 0 then
        fp.signals[#fp.signals + 1] = State.scriptTypes.Dynamic .. " dynamic scripts"
        fp.risks[#fp.risks + 1] = "DYNAMIC SCRIPTS — runtime code"
    end
    if State.scriptTypes.GCFunction > 0 then
        fp.signals[#fp.signals + 1] = State.scriptTypes.GCFunction .. " gc functions"
    end
    if #State.obfuscators > 0 then
        fp.serverAuthSignals = fp.serverAuthSignals + 1
        local counts = {}
        for _, o in ipairs(State.obfuscators) do counts[o.type] = (counts[o.type] or 0) + 1 end
        local parts = {}
        for k, v in pairs(counts) do parts[#parts + 1] = k .. ":" .. v end
        fp.signals[#fp.signals + 1] = "obfuscators — " .. table.concat(parts, ", ")
        fp.risks[#fp.risks + 1] = "OBFUSCATED — decompile unreliable"
    end

    local s = fp.serverAuthSignals - fp.clientAuthSignals
    if s >= 4 then
        fp.tier, fp.tierName, fp.confidence = "TIER 3", "server-auth + hardened", 85
        fp.recommendations[#fp.recommendations + 1] = "SAFE: TPs, ESP, fullbright, data browsers"
        fp.recommendations[#fp.recommendations + 1] = "AVOID: economy/damage remotes"
    elseif s >= 1 then
        fp.tier, fp.tierName, fp.confidence = "TIER 2", "hybrid validation", 70
        fp.recommendations[#fp.recommendations + 1] = "SAFE: movement, ESP, TPs, prompt automation"
        fp.recommendations[#fp.recommendations + 1] = "TEST-ON-ALT: spend/move/create remotes"
    else
        fp.tier, fp.tierName, fp.confidence = "TIER 1", "client-authoritative", 75
        fp.recommendations[#fp.recommendations + 1] = "FULL SURFACE: value edits, remote firing, auto-farm"
    end
    return fp
end

-- ============== EXPORT BUILDERS ==============

local function buildTxt(fp, genre)
    local buf = {}
    local function add(s) buf[#buf + 1] = s end

    add("==========================================")
    add("  PHANTOM SCANNER v20.0 EXPORT")
    add("==========================================")
    add("Game: " .. GameName)
    add("Place ID: " .. tostring(PlaceId))
    add("Date: " .. os.date("%Y-%m-%d %H:%M:%S"))
    add("Executor: " .. executorInfo .. " | UI: " .. usingLib)
    add("Instances: " .. State.stats.instancesWalked)
    add("Exec-discovered: " .. State.stats.execDiscovered)
    add("GC-discovered: " .. State.stats.gcDiscovered)
    add("Env dumped: " .. State.stats.envDumped)
    add("Garbage filtered: " .. State.stats.garbageFiltered)
    add("Obfuscated: " .. State.stats.obfuscated)
    add("Strings extracted: " .. State.stats.stringsExtracted)
    add("Diff: +" .. State.stats.diffAdded .. " / -" .. State.stats.diffRemoved)
    add("")

    add("TIER: " .. fp.tier .. " — " .. fp.tierName .. " (" .. fp.confidence .. "%)")
    add("GENRE: " .. genre.name .. " (" .. genre.confidence .. "%)")
    add("")
    add("-- SIGNALS --")
    for _, s in ipairs(fp.signals) do add("  * " .. s) end
    add("-- RISKS --")
    if #fp.risks == 0 then add("  none") end
    for _, r in ipairs(fp.risks) do add("  ! " .. r) end
    add("-- APPROACH --")
    for _, r in ipairs(fp.recommendations) do add("  > " .. r) end
    add("-- GENRE PLAYS --")
    for _, a in ipairs(genre.advice) do add("  + " .. a) end
    add("")
    add("NUMBERS")
    add("  Scripts: " .. State.stats.total .. " | src:" .. State.stats.source ..
        " bc:" .. State.stats.bytecode .. " fail:" .. State.stats.failed)
    add("  Remotes: " .. #State.remotes.events .. "E / " .. #State.remotes.functions .. "F")
    add("  Players: " .. #State.objects.players .. " | NPCs: " .. #State.objects.humanoids)
    add("  Values: " .. #State.objects.values .. " | Items: " .. #State.objects.tools)
    add("  Prompts: " .. #State.objects.prompts .. " | Spawns: " .. #State.objects.spawns)
    add("")
    add("SCRIPT TYPES")
    add("  Script: " .. State.scriptTypes.Script)
    add("  LocalScript: " .. State.scriptTypes.LocalScript)
    add("  ModuleScript: " .. State.scriptTypes.ModuleScript)
    add("  CoreScript: " .. State.scriptTypes.CoreScript)
    add("  Dynamic: " .. State.scriptTypes.Dynamic)
    add("  GCFunction: " .. State.scriptTypes.GCFunction)
    add("")

    add("========== SECURITY ==========")
    add("-- AC (" .. #State.acDetections .. ") --")
    for i, d in ipairs(State.acDetections) do
        if i > 100 then add("  ...more"); break end
        add("  " .. d.script .. " [L" .. d.line .. "] (" .. d.pattern .. "): " .. d.text)
    end
    add("-- BACKDOOR (" .. #State.bdDetections .. ") --")
    for i, d in ipairs(State.bdDetections) do
        if i > 100 then add("  ...more"); break end
        add("  " .. d.script .. " [L" .. d.line .. "] (" .. d.pattern .. "): " .. d.text)
    end
    add("-- WEBHOOKS (" .. #State.webhookHits .. ") --")
    for i, d in ipairs(State.webhookHits) do
        if i > 50 then add("  ...more"); break end
        add("  " .. d.script .. " [L" .. d.line .. "]: " .. d.text)
    end
    add("-- OBFUSCATORS (" .. #State.obfuscators .. ") --")
    for i, o in ipairs(State.obfuscators) do
        if i > 50 then add("  ...more"); break end
        add("  " .. o.script .. " -> " .. o.type)
    end
    add("")

    add("========== REMOTES ==========")
    for _, e in ipairs(State.remotes.events) do add("[E][" .. e.risk .. "] " .. e.path) end
    for _, f in ipairs(State.remotes.functions) do add("[F][" .. f.risk .. "] " .. f.path) end
    for _, b in ipairs(State.remotes.bindables) do add("[BE] " .. b.path) end
    for _, b in ipairs(State.remotes.bindableFuncs) do add("[BF] " .. b.path) end
    add("")

    add("========== REMOTE ARG PATTERNS ==========")
    for i, p in ipairs(State.remoteArgPatterns) do
        if i > 200 then add("  ...more"); break end
        add(string.format("[%s] %s.%s | args:%d | %s",
            p.script, p.receiver, p.method, p.argCount, table.concat(p.args, ", "):sub(1, 200)))
    end
    add("")

    add("========== OBJECTS ==========")
    add("-- PROMPTS (" .. #State.objects.prompts .. ") --")
    for _, p in ipairs(State.objects.prompts) do add(p.path) end
    add("-- CLICKS (" .. #State.objects.clickDetectors .. ") --")
    for _, c in ipairs(State.objects.clickDetectors) do add(c.path) end
    add("-- PLAYERS (" .. #State.objects.players .. ") --")
    for _, p in ipairs(State.objects.players) do
        add(string.format("%s (%s) | %d | HP:%s/%s WS:%s | %s @ %s",
            p.name, p.displayName, p.userId, tostring(p.hp), tostring(p.mhp), tostring(p.ws), p.path, p.pos))
    end
    add("-- NPCS (" .. #State.objects.humanoids .. ") --")
    for _, n in ipairs(State.objects.humanoids) do
        add(string.format("%s | HP:%s/%s WS:%s | %s", n.name, tostring(n.hp), tostring(n.mhp), tostring(n.ws), n.path))
    end
    add("-- TOOLS (" .. #State.objects.tools .. ") --")
    for _, t in ipairs(State.objects.tools) do add(t.path .. (t.tip ~= "" and (" | " .. t.tip) or "")) end
    add("-- SPAWNS (" .. #State.objects.spawns .. ") --")
    for _, s in ipairs(State.objects.spawns) do add(s.path .. " @ " .. s.pos) end
    add("-- VALUES (" .. #State.objects.values .. ") --")
    for _, v in ipairs(State.objects.values) do add("[" .. v.class .. "] " .. v.path .. " = " .. tostring(v.val or "?")) end
    add("")

    add("========== SCRIPT SOURCES ==========")
    add("Total: " .. State.stats.total .. " | SOURCE:" .. State.stats.source .. " BYTECODE:" .. State.stats.bytecode .. " FAILED:" .. State.stats.failed)
    add("")
    for i, r in ipairs(State.results) do
        if i % 3 == 0 then task.wait() end
        add("--------------------------------------------------")
        add("[" .. i .. "/" .. State.stats.total .. "] " .. r.className .. " (" .. r.scriptType .. ") | " .. r.path)
        add("STATUS: " .. r.status .. " | SIZE: " .. r.size .. (r.obfuscator and (" | OBF: " .. r.obfuscator) or ""))
        if r.strings and #r.strings > 0 then
            add("STRINGS (" .. #r.strings .. "): " .. table.concat(r.strings, " | "):sub(1, 800))
        end
        add("--------------------------------------------------")
        if r.status == "SOURCE" and #r.source > 0 then
            add(#r.source > CFG.maxSourceChars and (r.source:sub(1, CFG.maxSourceChars) .. "\n-- [TRUNCATED]") or r.source)
        elseif r.status == "BYTECODE" and CFG.saveBytecode and #r.bytecode > 0 then
            add("-- BYTECODE:")
            add(#r.bytecode > CFG.maxBytecodeDump and (r.bytecode:sub(1, CFG.maxBytecodeDump) .. "\n-- [TRUNCATED]") or r.bytecode)
        elseif r.status == "GARBAGE" then add("-- garbage source (filtered)")
        elseif r.status == "FAILED" then add("-- decompile failed")
        elseif r.status == "GONE" then add("-- destroyed")
        elseif r.status == "RUNTIME-THREAD" then add("-- runtime thread")
        elseif r.status == "GC-FUNCTION" then add("-- gc function")
        else add("-- no data") end
        add("")
    end
    add("==========================================")
    add("  END — PHANTOM v20.0")
    add("==========================================")

    local chunks = {}
    for i = 1, #buf, 500 do
        local p = {}
        for j = i, math.min(i + 499, #buf) do p[#p + 1] = buf[j] end
        chunks[#chunks + 1] = table.concat(p, "\n")
        if i % 2000 == 0 then task.wait() end
    end
    return table.concat(chunks, "\n")
end

local function buildJson(fp, genre)
    local out = {
        game={name=GameName, placeId=PlaceId},
        date=os.date("%Y-%m-%d %H:%M:%S"),
        executor=executorInfo, ui=usingLib,
        tier=fp, genre=genre,
        stats=State.stats, scriptTypes=State.scriptTypes,
        remotes=State.remotes,
        remoteArgPatterns=State.remoteArgPatterns,
        objects=State.objects, assets=State.assets,
        obfuscators=State.obfuscators,
        security={
            ac=State.acDetections, bd=State.bdDetections,
            webhooks=State.webhookHits, requires=State.requireMap,
        },
        scripts={},
    }
    for _, r in ipairs(State.results) do
        out.scripts[#out.scripts + 1] = {
            path=r.path, name=r.name, className=r.className,
            scriptType=r.scriptType, status=r.status, size=r.size,
            obfuscator=r.obfuscator,
            strings=r.strings,
            source=(r.status == "SOURCE" and r.source:sub(1, CFG.maxSourceChars) or nil),
            bytecode=(r.status == "BYTECODE" and r.bytecode:sub(1, CFG.maxBytecodeDump) or nil),
            envDump=r.envDump,
        }
        task.wait()
    end
    local ok, s = pcall(function() return HttpService:JSONEncode(out) end)
    return ok and s or nil
end

local function buildCsv()
    local rows = {"path,type,status,size,obfuscator,risk"}
    for _, r in ipairs(State.results) do
        local p = r.path:gsub('"', '""')
        rows[#rows + 1] = string.format('"%s",%s,%s,%d,%s,', p, r.scriptType, r.status, r.size, r.obfuscator or "")
        if #rows % 100 == 0 then task.wait() end
    end
    for _, e in ipairs(State.remotes.events) do
        rows[#rows + 1] = string.format('"%s","RemoteEvent","%s",0,,"%s"', e.path:gsub('"', '""'), "LIVE", e.risk)
    end
    for _, f in ipairs(State.remotes.functions) do
        rows[#rows + 1] = string.format('"%s","RemoteFunction","%s",0,,"%s"', f.path:gsub('"', '""'), "LIVE", f.risk)
    end
    return table.concat(rows, "\n")
end

-- ============== SPY ==============

local Spy = {
    enabled=false, log={}, propLog={}, maxLog=200, maxPropLog=200,
    hooked=false, origNamecall=nil, origIndex=nil, origNewindex=nil,
    requireHooked=false, origRequire=nil,
}

local function spyFormat(e)
    local parts = {}
    for i, a in ipairs(e.args or {}) do
        if i > 5 then break end
        local s = "?"
        pcall(function()
            if type(a) == "string" then s = '"' .. a:sub(1, 30) .. '"'
            elseif type(a) == "table" then s = "{table}"
            else s = tostring(a):sub(1, 30) end
        end)
        parts[#parts + 1] = s
    end
    return string.format("[%s] %s.%s(%s)", e.time, e.remote, e.method, table.concat(parts, ", "))
end

local function spyPush(e)
    Spy.log[#Spy.log + 1] = e
    if #Spy.log > Spy.maxLog then table.remove(Spy.log, 1) end
end

local function propPush(e)
    Spy.propLog[#Spy.propLog + 1] = e
    if #Spy.propLog > Spy.maxPropLog then table.remove(Spy.propLog, 1) end
end

local function installSpy()
    if Spy.hooked then return true end
    if not hookmetamethod or not getrawmetatable or not setreadonly or not getnamecallmethod then return false end
    local mt = getrawmetatable(game)
    local on, oi, oni = mt.__namecall, mt.__index, mt.__newindex
    setreadonly(mt, false)
    mt.__namecall = function(self, ...)
        if Spy.enabled and (getnamecallmethod() == "FireServer" or getnamecallmethod() == "InvokeServer") then
            local isR = false
            pcall(function() isR = self:IsA("RemoteEvent") or self:IsA("RemoteFunction") end)
            if isR then
                local path = "?"
                pcall(function() path = self:GetFullName() end)
                spyPush({time=os.date("%H:%M:%S"), remote=path, method=getnamecallmethod(), args={...}})
            end
        end
        return on(self, ...)
    end
    if oi then
        mt.__index = function(self, k)
            local r = oi(self, k)
            if Spy.enabled then
                pcall(function()
                    if self:IsA("ValueBase") and k == "Value" then
                        propPush({time=os.date("%H:%M:%S"), kind="READ", path=self:GetFullName(), key=k, value=tostring(r):sub(1, 60)})
                    end
                end)
            end
            return r
        end
    end
    if oni then
        mt.__newindex = function(self, k, v)
            if Spy.enabled then
                pcall(function()
                    if self:IsA("ValueBase") and k == "Value" then
                        propPush({time=os.date("%H:%M:%S"), kind="WRITE", path=self:GetFullName(), key=k, value=tostring(v):sub(1, 60)})
                    elseif self:IsA("Humanoid") and (k == "WalkSpeed" or k == "JumpPower" or k == "HipHeight") then
                        propPush({time=os.date("%H:%M:%S"), kind="WRITE", path=self:GetFullName(), key=k, value=tostring(v):sub(1, 60)})
                    end
                end)
            end
            return oni(self, k, v)
        end
    end
    setreadonly(mt, true)
    Spy.origNamecall, Spy.origIndex, Spy.origNewindex = on, oi, oni
    Spy.hooked = true
    return true
end

local function installRequireHook()
    if Spy.requireHooked or not hookfunction then return end
    pcall(function()
        local r = getgenv().require or require
        if not r then return end
        Spy.origRequire = r
        getgenv().require = hookfunction(r, function(m)
            if Spy.enabled then
                local p = "?"
                pcall(function() p = typeof(m) == "Instance" and m:GetFullName() or tostring(m) end)
                spyPush({time=os.date("%H:%M:%S"), remote=p, method="require", args={}})
            end
            return Spy.origRequire(m)
        end)
        Spy.requireHooked = true
    end)
end

local function uninstallSpy()
    if not Spy.hooked then return end
    if getrawmetatable and setreadonly then
        local mt = getrawmetatable(game)
        setreadonly(mt, false)
        if Spy.origNamecall then mt.__namecall = Spy.origNamecall end
        if Spy.origIndex then mt.__index = Spy.origIndex end
        if Spy.origNewindex then mt.__newindex = Spy.origNewindex end
        setreadonly(mt, true)
    end
    Spy.hooked = false
end

local function spyEnable()
    if not installSpy() then return false end
    installRequireHook()
    Spy.enabled = true
    Spy.log = {}
    Spy.propLog = {}
    return true
end

local function spyDisable() Spy.enabled = false end

local function spyText()
    if #Spy.log == 0 then return "no remote calls" end
    local out = {}
    for _, e in ipairs(Spy.log) do out[#out + 1] = spyFormat(e) end
    return table.concat(out, "\n")
end

local function propText()
    if #Spy.propLog == 0 then return "no property writes" end
    local out = {}
    for _, e in ipairs(Spy.propLog) do
        out[#out + 1] = string.format("[%s] %s %s.%s = %s", e.time, e.kind, e.path, e.key, e.value)
    end
    return table.concat(out, "\n")
end

-- ============== WATCHER ==============

local function installWatcher()
    if State.watcher.conn then return end
    State.watcher.conn = game.DescendantAdded:Connect(function(inst)
        if not State.watcher.enabled then return end
        local ok, cls = pcall(function() return inst.ClassName end)
        if ok and (cls == "LocalScript" or cls == "Script" or cls == "ModuleScript" or cls == "CoreScript") then
            State.watcher.queue[#State.watcher.queue + 1] = inst
        end
    end)
end

local function uninstallWatcher()
    if State.watcher.conn then
        pcall(function() State.watcher.conn:Disconnect() end)
        State.watcher.conn = nil
    end
end

-- ============== HELPERS UI ==============

local function copyText(t)
    if not setclipboard then UI:Notify({Title="Clipboard", Content="setclipboard unavailable", Time=3}); return end
    setclipboard(t)
    UI:Notify({Title="Copied", Content=#t .. " chars", Time=2})
end

local function getScriptList()
    local out = {}
    for _, r in ipairs(State.results) do
        if pathContains(r.path, State.scriptFilter) or pathContains(r.status, State.scriptFilter)
            or pathContains(r.scriptType, State.scriptFilter) then
            local d = string.format("[%s][%s] %s", r.status, r.scriptType, r.path)
            out[#out + 1] = #d > 100 and (d:sub(1, 97) .. "...") or d
        end
    end
    return out
end

local function findScript(display)
    for _, r in ipairs(State.results) do
        local d = string.format("[%s][%s] %s", r.status, r.scriptType, r.path)
        if #d > 100 then d = d:sub(1, 97) .. "..." end
        if d == display then return r end
    end
    return nil
end

local function getRemoteList()
    local out = {}
    for _, e in ipairs(State.remotes.events) do
        out[#out + 1] = "[E][" .. e.risk .. "] " .. e.path
    end
    for _, f in ipairs(State.remotes.functions) do
        out[#out + 1] = "[F][" .. f.risk .. "] " .. f.path
    end
    return out
end

local function getObjectList(kind)
    local out = {}
    if kind == "npcs" then
        for _, n in ipairs(State.objects.humanoids) do
            out[#out + 1] = string.format("%s | HP:%s/%s | %s", n.name, tostring(n.hp), tostring(n.mhp), n.path)
        end
    elseif kind == "players" then
        for _, p in ipairs(State.objects.players) do
            out[#out + 1] = string.format("%s (%s) | HP:%s/%s", p.name, p.displayName, tostring(p.hp), tostring(p.mhp))
        end
    elseif kind == "values" then
        for _, v in ipairs(State.objects.values) do
            out[#out + 1] = string.format("[%s] %s = %s", v.class, v.path, tostring(v.val or "?"))
        end
    elseif kind == "tools" then
        for _, t in ipairs(State.objects.tools) do
            out[#out + 1] = t.path .. (t.tip ~= "" and (" | " .. t.tip) or "")
        end
    elseif kind == "prompts" then
        for _, p in ipairs(State.objects.prompts) do out[#out + 1] = p.path end
    elseif kind == "clicks" then
        for _, c in ipairs(State.objects.clickDetectors) do out[#out + 1] = c.path end
    elseif kind == "spawns" then
        for _, s in ipairs(State.objects.spawns) do out[#out + 1] = s.path .. " @ " .. s.pos end
    end
    return out
end

-- ============== STAGE RUNNERS ==============

local function runStage(name, fn, doneMsg)
    if State.scanning then
        UI:Notify({Title="Busy", Content="Another scan is running", Time=2})
        return
    end
    State.scanning = true
    State.cancelRequested = false
    Progress.reset()
    UI:Notify({Title="Scan", Content=name .. " started", Time=2})
    task.spawn(function()
        local ok, err = pcall(fn)
        State.scanning = false
        if not ok then
            Progress.fail(err)
            UI:Notify({Title="Error", Content=tostring(err):sub(1, 100), Time=5})
            warn("[Phantom] " .. name .. " error: " .. tostring(err))
        elseif State.cancelRequested then
            Progress.fail("cancelled")
            UI:Notify({Title="Cancelled", Content=name .. " stopped", Time=3})
        else
            Progress.done(doneMsg)
            UI:Notify({Title="Done", Content=doneMsg, Time=3})
        end
    end)
end

local function stageWalk()
    unifiedWalk()
    discoverExecutorScripts()
    gcWalk()
    State.lastScan = os.time()
end

local function stageGrab()
    if #State.results == 0 then UI:Notify({Title="Walk first", Content="No scripts", Time=3}); return end
    grabSources()
    if CFG.autoDecompile then decompileAllRemaining() end
end

local function stageDecompile()
    if #State.results == 0 then UI:Notify({Title="Walk first", Content="No scripts", Time=3}); return end
    decompileAllRemaining()
end

local function stageEnv()
    if #State.results == 0 then UI:Notify({Title="Walk first", Content="No scripts", Time=3}); return end
    envWalk()
end

local function stageSecurity()
    if #State.results == 0 then UI:Notify({Title="Walk first", Content="No scripts", Time=3}); return end
    scanSecurity()
end

local function stageInfer()
    if #State.results == 0 then UI:Notify({Title="Walk first", Content="No scripts", Time=3}); return end
    inferRemoteArgs()
end

local function stageAnalyze()
    State.lastGenre = detectGenre()
    State.lastFingerprint = analyzeFingerprint()
    Progress.set("analyze", 1, "analysis complete")
end

local function stageExport()
    if #State.results == 0 then UI:Notify({Title="Nothing", Content="Walk first", Time=3}); return end
    if not State.lastFingerprint then stageAnalyze() end
    Progress.set("export", 0, "building txt")
    State.lastExport = buildTxt(State.lastFingerprint, State.lastGenre)
    SAVED_TXT = saveFile(State.lastExport, TXT_FILE)
    Progress.set("export", 0.5, "building json")
    if CFG.saveJson then
        State.lastJson = buildJson(State.lastFingerprint, State.lastGenre)
        if State.lastJson then SAVED_JSON = saveFile(State.lastJson, JSON_FILE) end
    end
    Progress.set("export", 0.8, "building csv")
    if CFG.saveCsv then
        State.lastCsv = buildCsv()
        SAVED_CSV = saveFile(State.lastCsv, CSV_FILE)
    end
    Progress.set("export", 1, "export complete")
    UI:Notify({Title="Saved", Content=(SAVED_TXT or "txt failed") .. " | " .. (SAVED_JSON or "json off"), Time=5})
end

local function stageFull()
    if #State.results == 0 then
        unifiedWalk()
    end
    discoverExecutorScripts()
    gcWalk()
    grabSources()
    decompileAllRemaining()
    envWalk()
    scanSecurity()
    inferRemoteArgs()
    stageAnalyze()
    stageExport()
    State.lastScan = os.time()
end

local function stageWatcher()
    local q = State.watcher.queue
    State.watcher.queue = {}
    if #q == 0 then UI:Notify({Title="Watcher", Content="Queue empty", Time=2}); return end
    local added = 0
    for _, inst in ipairs(q) do
        if inst.Parent then
            local ok, p = pcall(inst.GetFullName, inst)
            if ok then
                local r = addScriptEntry("[WATCHER] " .. p, inst.Name, inst.ClassName, inst)
                if r then
                    added = added + 1
                    if getsrc then
                        local ok2, src = pcall(getsrc, inst)
                        if ok2 and type(src) == "string" and #src > 0 then
                            r.source = src; r.size = #src; r.status = "SOURCE"
                            State.stats.source = State.stats.source + 1
                            if CFG.extractStrings then
                                r.strings = extractStrings(src)
                                State.stats.stringsExtracted = State.stats.stringsExtracted + #r.strings
                            end
                        end
                    end
                end
            end
        end
    end
    UI:Notify({Title="Watcher", Content="Processed " .. added .. " new scripts", Time=3})
end

-- ============== UI BUILD ==============

local Window = UI:MakeWindow({Title="Phantom Scanner v20", Author="SMITH"})

-- Overview
local Overview = Window:MakeTab({
    Title="Overview", Icon="rbxassetid://4370306966",
    Description="Rayfield Gen2 native progress + stages",
})
Overview:AddParagraph({
    Title="Game: " .. GameName,
    Description="Place: " .. tostring(PlaceId) .. " | Executor: " .. executorInfo .. " | UI: " .. usingLib,
})

local ProgressTab = Overview
Progress.init(ProgressTab)

Overview:AddSection({Title="Profile", Description="Quick = fast. Deep = gc + env + full workspace."})

local profileDropdown = Overview:AddDropdown({
    Title="Scan Profile",
    Values={"standard", "quick", "deep", "paranoid"},
    Default="standard",
    Callback=function(v)
        if v == "quick" then
            CFG.skipWorkspace=true; CFG.useGcWalk=false; CFG.useEnvDump=false
            CFG.scanCoreGui=false; CFG.scanBackpack=false; CFG.maxScripts=150
            CFG.wsDepthLimit=2
        elseif v == "deep" then
            CFG.skipWorkspace=false; CFG.useGcWalk=true; CFG.useEnvDump=true
            CFG.scanCoreGui=true; CFG.scanBackpack=true; CFG.maxScripts=0
            CFG.wsDepthLimit=10; CFG.gcFunctionCap=10000; CFG.parallelCap=6
        elseif v == "paranoid" then
            CFG.skipWorkspace=false; CFG.useGcWalk=true; CFG.useEnvDump=true
            CFG.scanCoreGui=true; CFG.scanBackpack=true; CFG.maxScripts=0
            CFG.wsDepthLimit=20; CFG.gcFunctionCap=20000; CFG.parallelCap=8
            CFG.maxInstances=10000000
        else
            CFG.skipWorkspace=false; CFG.useGcWalk=true; CFG.useEnvDump=true
            CFG.scanCoreGui=true; CFG.scanBackpack=true; CFG.maxScripts=0
            CFG.wsDepthLimit=5; CFG.gcFunctionCap=5000; CFG.parallelCap=4
            CFG.maxInstances=5000000
        end
        UI:Notify({Title="Profile", Content=v, Time=2})
    end,
})

Overview:AddSection({Title="Scan"})

Overview:AddButton({
    Title="Run Full Scan (v20)",
    Description="Walk + exec + gc → sources → decompile → env → security → infer → analyze → txt/json/csv",
    Callback=function() runStage("Full scan", stageFull, "full scan complete") end,
})
Overview:AddButton({
    Title="Deep Walk Only",
    Description="Containers + executor + getgc. No source grab.",
    Callback=function() runStage("Deep walk", stageWalk, "walk complete") end,
})
Overview:AddButton({
    Title="Grab Sources",
    Description="getsrc / bytecode with garbage filter + string extraction.",
    Callback=function() runStage("Sources", stageGrab, "sources complete") end,
})
Overview:AddButton({
    Title="Decompile Failed",
    Description="Parallel decompile retry.",
    Callback=function() runStage("Decompile", stageDecompile, "decompile complete") end,
})
Overview:AddButton({
    Title="Dump Environments",
    Description="getsenv for ModuleScripts / LocalScripts.",
    Callback=function() runStage("Env dump", stageEnv, "env complete") end,
})
Overview:AddButton({
    Title="Security Scan",
    Description="AC / backdoor / webhook / require patterns.",
    Callback=function() runStage("Security", stageSecurity, "security complete") end,
})
Overview:AddButton({
    Title="Infer Remote Args",
    Description="Extract FireServer / InvokeServer argument patterns.",
    Callback=function() runStage("Infer", stageInfer, "inference complete") end,
})
Overview:AddButton({
    Title="Analyze Tier + Genre",
    Description="Classify the game.",
    Callback=function() runStage("Analyze", stageAnalyze, "analysis complete") end,
})
Overview:AddButton({
    Title="Cancel Scan",
    Description="Stop the active scan at the next yield.",
    Callback=function()
        if State.scanning then
            State.cancelRequested = true
            UI:Notify({Title="Cancel", Content="Stop requested", Time=2})
        else
            UI:Notify({Title="Idle", Content="Nothing running", Time=2})
        end
    end,
})

Overview:AddSection({Title="Automation"})

Overview:AddToggle({
    Title="Auto Scan On Load",
    Default=false,
    Callback=function(v) CFG.autoScan = v end,
})
Overview:AddToggle({
    Title="Auto Decompile After Grab",
    Default=false,
    Callback=function(v) CFG.autoDecompile = v end,
})
Overview:AddToggle({
    Title="Live Script Watcher",
    Description="Capture scripts loaded after the walk.",
    Default=false,
    Callback=function(v)
        State.watcher.enabled = v
        if v then installWatcher() else uninstallWatcher() end
    end,
})
Overview:AddButton({
    Title="Process Watcher Queue",
    Callback=function() runStage("Watcher", stageWatcher, "watcher processed") end,
})

Overview:AddSection({Title="Export"})

Overview:AddButton({
    Title="Export TXT + JSON + CSV",
    Callback=function() runStage("Export", stageExport, "export complete") end,
})
Overview:AddButton({
    Title="Copy TXT Export",
    Callback=function()
        if not State.lastExport then
            if #State.results == 0 then UI:Notify({Title="Nothing", Content="Scan first", Time=2}); return end
            stageAnalyze(); State.lastExport = buildTxt(State.lastFingerprint, State.lastGenre)
        end
        copyText(State.lastExport)
    end,
})
Overview:AddButton({
    Title="Copy JSON Export",
    Callback=function()
        if not State.lastJson then
            if #State.results == 0 then UI:Notify({Title="Nothing", Content="Scan first", Time=2}); return end
            if not State.lastFingerprint then stageAnalyze() end
            State.lastJson = buildJson(State.lastFingerprint, State.lastGenre)
        end
        if State.lastJson then copyText(State.lastJson) end
    end,
})
Overview:AddButton({
    Title="Copy CSV Export",
    Callback=function()
        if not State.lastCsv then State.lastCsv = buildCsv() end
        copyText(State.lastCsv)
    end,
})
Overview:AddButton({
    Title="Copy Save Paths",
    Callback=function()
        copyText(table.concat({SAVED_TXT or "-", SAVED_JSON or "-", SAVED_CSV or "-"}, "\n"))
    end,
})

-- Stats
local Stats = Window:MakeTab({Title="Stats", Icon="rbxassetid://4370306966"})
local statsPara = Stats:AddParagraph({Title="No scan", Description="Run a stage"})

local function statsText()
    return string.format(
        "scripts:%d | remotes:%dE/%dF | npcs:%d | players:%d\n" ..
        "values:%d | tools:%d | prompts:%d | spawns:%d\n" ..
        "Script:%d Local:%d Module:%d Core:%d Dynamic:%d GC:%d\n" ..
        "gc:%d | env:%d | obf:%d | garbage:%d | strings:%d\n" ..
        "diff: +%d / -%d | instances:%d | containers failed:%d",
        State.stats.total,
        #State.remotes.events, #State.remotes.functions,
        #State.objects.humanoids, #State.objects.players,
        #State.objects.values, #State.objects.tools,
        #State.objects.prompts, #State.objects.spawns,
        State.scriptTypes.Script, State.scriptTypes.LocalScript,
        State.scriptTypes.ModuleScript, State.scriptTypes.CoreScript,
        State.scriptTypes.Dynamic, State.scriptTypes.GCFunction,
        State.stats.gcDiscovered, State.stats.envDumped,
        State.stats.obfuscated, State.stats.garbageFiltered,
        State.stats.stringsExtracted,
        State.stats.diffAdded, State.stats.diffRemoved,
        State.stats.instancesWalked, State.stats.containersFailed
    )
end

Stats:AddButton({
    Title="Refresh Stats",
    Callback=function() statsPara:Set({Title="Stats", Description=statsText()}) end,
})

task.spawn(function()
    while true do
        task.wait(2)
        pcall(function() statsPara:Set({Title="Stats", Description=statsText()}) end)
    end
end)

-- Scripts
local Scripts = Window:MakeTab({Title="Scripts", Icon="rbxassetid://4370306966"})
local selectedScript

Scripts:AddInput({
    Title="Filter",
    Placeholder="path / status / type",
    Callback=function(v) State.scriptFilter = v end,
})

local scriptDropdown = Scripts:AddDropdown({
    Title="Script",
    Values={"(refresh first)"},
    Default="(refresh first)",
    Callback=function(v) selectedScript = v end,
})

Scripts:AddButton({
    Title="Refresh Script List",
    Callback=function()
        local list = getScriptList()
        if #list == 0 then UI:Notify({Title="Empty", Content="Walk first", Time=2}); return end
        scriptDropdown:Refresh(list)
        UI:Notify({Title="Loaded", Content=#list .. " scripts", Time=2})
    end,
})
Scripts:AddButton({
    Title="Copy Selected Source",
    Callback=function()
        if not selectedScript then return end
        local r = findScript(selectedScript)
        if not r then return end
        if r.status == "SOURCE" then copyText(r.source)
        elseif r.status == "BYTECODE" then copyText(r.bytecode)
        else UI:Notify({Title="No data", Content=r.status, Time=2}) end
    end,
})
Scripts:AddButton({
    Title="Copy Selected Strings",
    Callback=function()
        if not selectedScript then return end
        local r = findScript(selectedScript)
        if not r or #r.strings == 0 then UI:Notify({Title="Empty", Content="No strings", Time=2}); return end
        copyText(table.concat(r.strings, "\n"))
    end,
})
Scripts:AddButton({
    Title="Force Decompile Selected",
    Callback=function()
        if not selectedScript then return end
        local r = findScript(selectedScript)
        if not r then return end
        task.spawn(function()
            if decompileOne(r) then UI:Notify({Title="Decompiled", Content="Source available", Time=2})
            else UI:Notify({Title="Failed", Content="Empty result", Time=3}) end
        end)
    end,
})

-- Remotes
local Remotes = Window:MakeTab({Title="Remotes", Icon="rbxassetid://4370306966"})
local selectedRemote

local remoteDropdown = Remotes:AddDropdown({
    Title="Remote",
    Values={"(refresh first)"},
    Default="(refresh first)",
    Callback=function(v) selectedRemote = v end,
})

Remotes:AddButton({
    Title="Refresh Remote List",
    Callback=function()
        local list = getRemoteList()
        if #list == 0 then UI:Notify({Title="Empty", Content="Walk first", Time=2}); return end
        remoteDropdown:Refresh(list)
        UI:Notify({Title="Loaded", Content=#list .. " remotes", Time=2})
    end,
})
Remotes:AddButton({
    Title="Copy Selected Remote Path",
    Callback=function()
        if not selectedRemote then return end
        copyText((selectedRemote:gsub("^%[[EF]%]%[[%u]+%] ", "")))
    end,
})
Remotes:AddButton({
    Title="Copy All Remotes",
    Callback=function() copyText(table.concat(getRemoteList(), "\n")) end,
})
Remotes:AddButton({
    Title="Copy Remote Arg Patterns",
    Callback=function()
        local out = {}
        for _, p in ipairs(State.remoteArgPatterns) do
            out[#out + 1] = string.format("[%s] %s.%s(%s)", p.script, p.receiver, p.method, table.concat(p.args, ", "))
        end
        if #out == 0 then UI:Notify({Title="Empty", Content="Run infer first", Time=2}); return end
        copyText(table.concat(out, "\n"))
    end,
})

Remotes:AddSection({Title="Live Spy", Description="namecall + __index + __newindex + require"})
Remotes:AddToggle({
    Title="Enable Live Spy",
    Default=false,
    Callback=function(v)
        if v then
            if spyEnable() then UI:Notify({Title="Spy ON", Content="All hooks installed", Time=2})
            else UI:Notify({Title="Failed", Content="Missing executor funcs", Time=4}) end
        else
            spyDisable()
            UI:Notify({Title="Spy OFF", Content="Hooks idle", Time=2})
        end
    end,
})
Remotes:AddButton({
    Title="Copy Spy Log",
    Callback=function() copyText(spyText()) end,
})
Remotes:AddButton({
    Title="Copy Property Log",
    Callback=function() copyText(propText()) end,
})
Remotes:AddButton({
    Title="Clear Spy Logs",
    Callback=function() Spy.log = {}; Spy.propLog = {}; UI:Notify({Title="Cleared", Content="Logs reset", Time=1}) end,
})

-- Targets
local Targets = Window:MakeTab({Title="Targets", Icon="rbxassetid://4370306966"})
local selectedTargetRemote

local targetRemoteDropdown = Targets:AddDropdown({
    Title="Target Remote",
    Values={"(refresh first)"},
    Default="(refresh first)",
    Callback=function(v) selectedTargetRemote = v end,
})

Targets:AddButton({
    Title="Refresh Target Remotes",
    Callback=function()
        local list = getRemoteList()
        if #list == 0 then UI:Notify({Title="Empty", Content="Walk first", Time=2}); return end
        targetRemoteDropdown:Refresh(list)
    end,
})
Targets:AddButton({
    Title="Copy FireServer Template",
    Callback=function()
        if not selectedTargetRemote then return end
        local path = selectedTargetRemote:gsub("^%[[EF]%]%[[%u]+%] ", "")
        copyText(string.format(
            "local remote = game:GetService(\"ReplicatedStorage\"):WaitForChild(\"%s\", true)\n" ..
            "-- if not found, use path: %s\nremote:FireServer(--[[args]])\n",
            path:match("([^%.]+)$") or path, path))
    end,
})
Targets:AddButton({
    Title="Copy InvokeServer Template",
    Callback=function()
        if not selectedTargetRemote then return end
        local path = selectedTargetRemote:gsub("^%[[EF]%]%[[%u]+%] ", "")
        copyText(string.format(
            "local rf = game:GetService(\"ReplicatedStorage\"):WaitForChild(\"%s\", true)\n" ..
            "local ok, result = pcall(function() return rf:InvokeServer(--[[args]]) end)\n" ..
            "print(ok, result)\n",
            path:match("([^%.]+)$") or path))
    end,
})
Targets:AddButton({
    Title="Copy Walkspeed Loop",
    Callback=function()
        copyText([[
local lp = game:GetService("Players").LocalPlayer
local hum = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
if hum then hum.WalkSpeed = 80 end
-- reapply on respawn
lp.CharacterAdded:Connect(function(c)
    local h = c:WaitForChild("Humanoid")
    h.WalkSpeed = 80
end)
]])
    end,
})
Targets:AddButton({
    Title="Copy ESP Highlight",
    Callback=function()
        copyText([[
local Players = game:GetService("Players")
local lp = Players.LocalPlayer
local function add(plr)
    if plr == lp then return end
    local function hook(char)
        local h = Instance.new("Highlight")
        h.Name = "PhantomESP"
        h.FillColor = Color3.fromRGB(255, 80, 80)
        h.OutlineColor = Color3.fromRGB(255, 255, 255)
        h.Parent = char
    end
    if plr.Character then hook(plr.Character) end
    plr.CharacterAdded:Connect(hook)
end
for _, p in ipairs(Players:GetPlayers()) do add(p) end
Players.PlayerAdded:Connect(add)
]])
    end,
})
Targets:AddButton({
    Title="Copy Prompt Auto Loop",
    Callback=function()
        copyText([[
local ws = game:GetService("Workspace")
task.spawn(function()
    while task.wait(0.5) do
        for _, d in ipairs(ws:GetDescendants()) do
            if d:IsA("ProximityPrompt") and d.Enabled then
                pcall(function() d:InputHoldBegin() end)
                task.wait(0.1)
                pcall(function() d:InputHoldEnd() end)
            end
        end
    end
end)
]])
    end,
})
Targets:AddButton({
    Title="Copy Value Watcher",
    Callback=function()
        copyText([[
local ws = game:GetService("Workspace")
local seen = {}
task.spawn(function()
    while task.wait(1) do
        for _, d in ipairs(ws:GetDescendants()) do
            if d:IsA("ValueBase") and not seen[d] then
                seen[d] = true
                print("[VALUE]", d:GetFullName(), "=", d.Value)
                d.Changed:Connect(function(v)
                    print("[VALUE CHANGED]", d:GetFullName(), "=", tostring(v))
                end)
            end
        end
    end
end)
]])
    end,
})

-- Objects
local Objects = Window:MakeTab({Title="Objects", Icon="rbxassetid://4370306966"})
local objKind = "npcs"
local selectedObj

Objects:AddDropdown({
    Title="Kind",
    Values={"npcs","players","values","tools","prompts","clicks","spawns"},
    Default="npcs",
    Callback=function(v) objKind = v end,
})
local objDropdown = Objects:AddDropdown({
    Title="Items", Values={"(refresh first)"}, Default="(refresh first)",
    Callback=function(v) selectedObj = v end,
})
Objects:AddButton({
    Title="Refresh Items",
    Callback=function()
        local list = getObjectList(objKind)
        if #list == 0 then UI:Notify({Title="Empty", Content="No " .. objKind, Time=2}); return end
        objDropdown:Refresh(list)
    end,
})
Objects:AddButton({
    Title="Copy Selected",
    Callback=function()
        if selectedObj and selectedObj ~= "(refresh first)" then copyText(selectedObj) end
    end,
})
Objects:AddButton({
    Title="Copy All Current Kind",
    Callback=function()
        local list = getObjectList(objKind)
        if #list > 0 then copyText(table.concat(list, "\n")) end
    end,
})

-- Security
local Security = Window:MakeTab({Title="Security", Icon="rbxassetid://4370306966"})
local secPara = Security:AddParagraph({Title="No scan", Description="Run Security Scan"})

local function secText()
    return string.format(
        "AC: %d | Backdoor: %d | Webhooks: %d | require: %d | Obfuscators: %d",
        #State.acDetections, #State.bdDetections, #State.webhookHits,
        #State.requireMap, #State.obfuscators)
end

Security:AddButton({
    Title="Refresh Summary",
    Callback=function() secPara:Set({Title="Security", Description=secText()}) end,
})
Security:AddButton({
    Title="Copy AC Report",
    Callback=function()
        local out = {}
        for i, d in ipairs(State.acDetections) do
            if i > 100 then break end
            out[#out + 1] = string.format("%s [L%d] (%s): %s", d.script, d.line, d.pattern, d.text)
        end
        copyText(table.concat(out, "\n"))
    end,
})
Security:AddButton({
    Title="Copy Backdoor Report",
    Callback=function()
        local out = {}
        for i, d in ipairs(State.bdDetections) do
            if i > 100 then break end
            out[#out + 1] = string.format("%s [L%d] (%s): %s", d.script, d.line, d.pattern, d.text)
        end
        copyText(table.concat(out, "\n"))
    end,
})
Security:AddButton({
    Title="Copy Webhook Report",
    Callback=function()
        local out = {}
        for i, d in ipairs(State.webhookHits) do
            if i > 50 then break end
            out[#out + 1] = string.format("%s [L%d]: %s", d.script, d.line, d.text)
        end
        copyText(table.concat(out, "\n"))
    end,
})
Security:AddButton({
    Title="Copy Obfuscator Report",
    Callback=function()
        local out = {}
        for _, o in ipairs(State.obfuscators) do out[#out + 1] = o.script .. " -> " .. o.type end
        copyText(table.concat(out, "\n"))
    end,
})

-- Settings
local Settings = Window:MakeTab({Title="Settings", Icon="rbxassetid://4370306966"})

Settings:AddSection({Title="Performance"})
Settings:AddSlider({Title="Frame Budget (ms)", Min=1, Max=30, Default=8,
    Callback=function(v) CFG.frameBudgetMS = v end})
Settings:AddSlider({Title="Max Instances", Min=10000, Max=10000000, Default=5000000,
    Callback=function(v) CFG.maxInstances = v end})
Settings:AddSlider({Title="Decompile Retries", Min=1, Max=5, Default=2,
    Callback=function(v) CFG.decompRetries = v end})

Settings:AddSection({Title="Coverage"})
Settings:AddToggle({Title="getgc() Walk", Default=true, Callback=function(v) CFG.useGcWalk = v end})
Settings:AddSlider({Title="GC Function Cap", Min=100, Max=20000, Default=5000,
    Callback=function(v) CFG.gcFunctionCap = v end})
Settings:AddToggle({Title="getsenv() Dump", Default=true, Callback=function(v) CFG.useEnvDump = v end})
Settings:AddToggle({Title="Scan CoreGui", Default=true, Callback=function(v) CFG.scanCoreGui = v end})
Settings:AddToggle({Title="Scan Backpack", Default=true, Callback=function(v) CFG.scanBackpack = v end})
Settings:AddToggle({Title="Executor Discovery", Default=true, Callback=function(v) CFG.useExecDiscovery = v end})
Settings:AddToggle({Title="Infer Remote Args", Default=true, Callback=function(v) CFG.inferRemoteArgs = v end})
Settings:AddToggle({Title="Extract Strings", Default=true, Callback=function(v) CFG.extractStrings = v end})
Settings:AddToggle({Title="Filter Garbage", Default=true, Callback=function(v) CFG.filterGarbage = v end})
Settings:AddToggle({Title="Parallel Decompile", Default=true, Callback=function(v) CFG.parallelDecompile = v end})
Settings:AddSlider({Title="Parallel Cap", Min=1, Max=16, Default=4,
    Callback=function(v) CFG.parallelCap = v end})
Settings:AddToggle({Title="Diff Mode", Default=true, Callback=function(v) CFG.useDiff = v end})
Settings:AddToggle({Title="Save JSON", Default=true, Callback=function(v) CFG.saveJson = v end})
Settings:AddToggle({Title="Save CSV", Default=true, Callback=function(v) CFG.saveCsv = v end})

Settings:AddSection({Title="Anti-Freeze"})
Settings:AddToggle({Title="Skip Workspace", Default=false, Callback=function(v) CFG.skipWorkspace = v end})
Settings:AddSlider({Title="Workspace Depth", Min=0, Max=20, Default=5,
    Callback=function(v) CFG.wsDepthLimit = v end})
Settings:AddSlider({Title="Yield Chunk", Min=1, Max=100, Default=10,
    Callback=function(v) CFG.yieldChunk = v end})
Settings:AddSlider({Title="Max Scripts", Min=0, Max=5000, Default=0,
    Callback=function(v) CFG.maxScripts = v end})

Settings:AddSection({Title="Output"})
Settings:AddSlider({Title="Max Source Chars", Min=10000, Max=2000000, Default=500000,
    Callback=function(v) CFG.maxSourceChars = v end})
Settings:AddSlider({Title="Max Bytecode Dump", Min=1000, Max=200000, Default=50000,
    Callback=function(v) CFG.maxBytecodeDump = v end})
Settings:AddToggle({Title="Save Bytecode", Default=true, Callback=function(v) CFG.saveBytecode = v end})

Settings:AddSection({Title="Unload"})
Settings:AddButton({
    Title="Unload Scanner",
    Description="Destroy UI, restore hooks, clear state.",
    Callback=function()
        spyDisable(); uninstallSpy(); uninstallWatcher()
        State.results = {}; State.hashes = {}
        State.remotes = {events={}, functions={}, bindables={}, bindableFuncs={}}
        State.objects = {prompts={}, clickDetectors={}, humanoids={}, spawns={}, values={}, players={}, tools={}}
        State.assets = {sounds={}, animations={}}
        State.acDetections = {}; State.bdDetections = {}; State.webhookHits = {}
        State.requireMap = {}; State.obfuscators = {}
        State.remoteArgPatterns = {}; State.envDumps = {}; State.gcFunctions = {}
        Spy.log = {}; Spy.propLog = {}
        UI:Destroy()
        print("[Phantom v20] unloaded")
    end,
})

-- ============== INIT ==============

UI:Init()

print("[Phantom v20.0] loaded")
print("[Phantom v20.0] Game: " .. GameName .. " | PlaceId: " .. tostring(PlaceId))
print("[Phantom v20.0] Executor: " .. executorInfo .. " | UI: " .. usingLib)
print("[Phantom v20.0] TXT: " .. TXT_FILE .. " | JSON: " .. JSON_FILE .. " | CSV: " .. CSV_FILE)
print("[Phantom v20.0] Rayfield Gen2 native progress enabled")
print("BUILD OK")

if CFG.autoScan then
    task.delay(2, function()
        runStage("Auto scan", stageFull, "auto scan complete")
    end)
end
