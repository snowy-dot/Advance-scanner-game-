--!nocheck
-- ==============================================================
--  PHANTOM SCANNER v19.0 — GETGC + CLOSURE ANALYSIS + FULL SPY
--  UI: Rayfield (primary) → inline fallback
--  New in v19:
--    - getgc() walk (catches loadstring'd code not in tree)
--    - getsenv() env dump (module export analysis)
--    - obfuscator detection (Luraph/Moonsec/IronBrew/PSU)
--    - garbage source filter (keeps stats honest)
--    - parallel decompile (concurrency capped)
--    - remote arg inference from source
--    - __index/__newindex spy (property mutations)
--    - require() hook
--    - JSON export alongside .txt
--    - chunked export builder (no 500ms freeze)
--    - fixed: getrunningScripts thread handling
--    - fixed: Dynamic type dedup hash
--    - fixed: needDecomp negative guard
--    - fixed: buildExport yield placement
--    - fixed: ServerScriptService/ServerStorage removed (client-empty)
--    - fixed: CoreGui children double-walk removed
-- ==============================================================

local Players            = game:GetService("Players")
local RunService         = game:GetService("RunService")
local HttpService        = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")

local LocalPlayer = Players.LocalPlayer
local unpack = table.unpack or unpack

-- ============== EXECUTOR FUNC RESOLUTION ==============

local function getExecFunc(name)
    local ok, fn = pcall(function() return getgenv()[name] end)
    if ok and type(fn) == "function" then return fn end
    return _G[name]
end

local getsrc            = getExecFunc("getsrc")
local decompile         = getExecFunc("decompile")
local getscriptbytecode = getExecFunc("getscriptbytecode")
local writefile         = getExecFunc("writefile")
local setclipboard      = getExecFunc("setclipboard")
local identifyexecutor  = getExecFunc("identifyexecutor")
local hookmetamethod    = getExecFunc("hookmetamethod")
local getrawmetatable   = getExecFunc("getrawmetatable")
local setreadonly       = getExecFunc("setreadonly")
local getnamecallmethod = getExecFunc("getnamecallmethod")
local getscripts        = getExecFunc("getscripts")
local getloadedModules  = getExecFunc("getloadedModules")
local getrunningScripts = getExecFunc("getrunningScripts")
-- v19 NEW
local getgc             = getExecFunc("getgc")
local hookfunction      = getExecFunc("hookfunction")
local getsenv           = getExecFunc("getsenv")
local getrenv           = getExecFunc("getrenv")
local getconstants      = getExecFunc("getconstants")
local getupvalues       = getExecFunc("getupvalues")
local debuginfo         = debug and debug.info

if not writefile then warn("[Phantom v19] CRITICAL: writefile not available.") end

-- ============== GAME IDENTITY ==============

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

local function sanitizeFilename(str)
    return tostring(str):gsub("[^%w%-_]", "_"):sub(1, 50)
end

local safeGameName = sanitizeFilename(GameName)
local timestamp = os.time()
local EXPORT_FILENAME = safeGameName .. "_" .. tostring(PlaceId) .. ".txt"
local JSON_FILENAME   = safeGameName .. "_" .. tostring(PlaceId) .. ".json"

-- ============== SAVE HELPERS ==============

local SAVED_PATH = nil
local SAVED_JSON = nil

local function attemptSave(content, filename)
    if not writefile then return nil end
    local ok, err = pcall(function() writefile(filename, content) end)
    if ok then
        print("[Phantom SAVE] OK: " .. filename)
        return filename
    end
    print("[Phantom SAVE] write failed: " .. tostring(err))
    local retryName = filename:gsub("%.txt$", "_"):gsub("%.json$", "_")
    retryName = retryName .. "_" .. tostring(timestamp) .. filename:match("%.[^%.]+$")
    local ok2 = pcall(function() writefile(retryName, content) end)
    if ok2 then
        print("[Phantom SAVE] OK (retry): " .. retryName)
        return retryName
    end
    return nil
end

-- ============== UI LIB (Rayfield → inline) ==============

local UI
local usingLib = "unknown"

local rayfieldUrls = {
    "https://raw.githubusercontent.com/Dawid-scripts/Rayfield/main/source",
    "https://raw.githubusercontent.com/shlexware/Rayfield/main/source",
    "https://raw.githubusercontent.com/EazyAD/Rayfield/main/source",
    "https://pastebin.com/raw/BtmqPqQ0",
    "https://raw.githubusercontent.com/iRayfield/Rayfield/main/source",
}
for _, url in ipairs(rayfieldUrls) do
    local ok, src = pcall(function() return game:HttpGet(url) end)
    if ok and src and #src > 1000 and src:find("CreateWindow", 1, true) then
        local ok2, lib = pcall(function() return loadstring(src)() end)
        if ok2 and lib and lib.CreateWindow then
            UI = lib
            usingLib = "rayfield"
            print("[Phantom UI] Rayfield loaded from " .. url)
            break
        end
    end
end

if usingLib == "rayfield" then
    local Rayfield = UI
    local Shim = {}
    function Shim:MakeWindow(opts)
        local w = Rayfield:CreateWindow({
            Name = opts.Title,
            LoadingTitle = opts.Title,
            LoadingSubtitle = opts.Author or "SMITH",
            ConfigurationSaving = { Enabled = false },
            KeySystem = false,
        })
        function w:MakeTab(tOpts)
            local tab = Rayfield:CreateTab(tOpts.Title, tOpts.Icon)
            local wrapped = {}
            function wrapped:AddParagraph(pOpts)
                Rayfield:CreateParagraph({ Title = pOpts.Title or "", Content = pOpts.Description or "" })
            end
            function wrapped:AddSection(sOpts)
                if sOpts.Description and sOpts.Description ~= "" then
                    Rayfield:CreateParagraph({ Title = sOpts.Title or "", Content = sOpts.Description })
                else
                    Rayfield:CreateSection(sOpts.Title or "")
                end
            end
            function wrapped:AddButton(bOpts)
                if bOpts.Description and bOpts.Description ~= "" then
                    Rayfield:CreateParagraph({ Title = "", Content = bOpts.Description })
                end
                Rayfield:CreateButton({ Name = bOpts.Title, Callback = bOpts.Callback })
            end
            function wrapped:AddToggle(tOpts)
                if tOpts.Description and tOpts.Description ~= "" then
                    Rayfield:CreateParagraph({ Title = "", Content = tOpts.Description })
                end
                Rayfield:CreateToggle({ Name = tOpts.Title, CurrentValue = tOpts.Default or false, Callback = tOpts.Callback })
            end
            function wrapped:AddSlider(sOpts)
                if sOpts.Description and sOpts.Description ~= "" then
                    Rayfield:CreateParagraph({ Title = "", Content = sOpts.Description })
                end
                Rayfield:CreateSlider({
                    Name = sOpts.Title,
                    Range = { sOpts.Min, sOpts.Max },
                    Increment = 1,
                    Suffix = "",
                    CurrentValue = sOpts.Default,
                    Callback = sOpts.Callback,
                })
            end
            function wrapped:AddDropdown(dOpts)
                if dOpts.Description and dOpts.Description ~= "" then
                    Rayfield:CreateParagraph({ Title = "", Content = dOpts.Description })
                end
                local dd = Rayfield:CreateDropdown({
                    Name = dOpts.Title,
                    Options = dOpts.Values or {},
                    CurrentOption = dOpts.Default or (dOpts.Values and dOpts.Values[1]) or "",
                    Callback = dOpts.Callback,
                })
                return dd
            end
            function wrapped:AddInput(iOpts)
                if iOpts.Description and iOpts.Description ~= "" then
                    Rayfield:CreateParagraph({ Title = "", Content = iOpts.Description })
                end
                Rayfield:CreateInput({
                    Name = iOpts.Title,
                    PlaceholderText = iOpts.Placeholder or "",
                    Callback = iOpts.Callback,
                })
            end
            return wrapped
        end
        return w
    end
    function Shim:Notify(nOpts)
        Rayfield:Notify({ Title = nOpts.Title, Content = nOpts.Content, Duration = nOpts.Time or 4 })
    end
    function Shim:Init() end
    function Shim:Destroy()
        pcall(function() Rayfield:Destroy() end)
    end
    UI = Shim
else
    warn("[Phantom UI] Rayfield unreachable — building inline fallback")
    usingLib = "inline"
    local UserInputService = game:GetService("UserInputService")
    local parentTarget
    pcall(function() parentTarget = game:GetService("CoreGui") end)
    if not parentTarget then parentTarget = LocalPlayer:WaitForChild("PlayerGui") end

    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = "Phantom_v19"
    screenGui.ResetOnSpawn = false
    screenGui.DisplayOrder = 9999
    screenGui.Parent = parentTarget

    local mainFrame = Instance.new("Frame")
    mainFrame.Size = UDim2.new(0, 560, 0, 480)
    mainFrame.Position = UDim2.new(0, 20, 0, 20)
    mainFrame.BackgroundColor3 = Color3.fromRGB(20, 20, 26)
    mainFrame.BorderSizePixel = 0
    mainFrame.Parent = screenGui
    local c1 = Instance.new("UICorner") c1.CornerRadius = UDim.new(0, 8) c1.Parent = mainFrame

    local titleBar = Instance.new("TextLabel")
    titleBar.Size = UDim2.new(1, 0, 0, 32)
    titleBar.BackgroundColor3 = Color3.fromRGB(14, 14, 20)
    titleBar.TextColor3 = Color3.fromRGB(220, 200, 255)
    titleBar.Font = Enum.Font.SourceSansBold
    titleBar.TextSize = 15
    titleBar.Text = "  Phantom Scanner v19 (fallback)"
    titleBar.TextXAlignment = Enum.TextXAlignment.Left
    titleBar.Parent = mainFrame

    local tabBar = Instance.new("Frame")
    tabBar.Position = UDim2.new(0, 0, 0, 32)
    tabBar.Size = UDim2.new(1, 0, 0, 28)
    tabBar.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
    tabBar.BorderSizePixel = 0
    tabBar.Parent = mainFrame
    local tcl = Instance.new("UIListLayout")
    tcl.FillDirection = Enum.FillDirection.Horizontal
    tcl.Padding = UDim.new(0, 2)
    tcl.Parent = tabBar

    local content = Instance.new("ScrollingFrame")
    content.Position = UDim2.new(0, 8, 0, 68)
    content.Size = UDim2.new(1, -16, 1, -76)
    content.BackgroundColor3 = Color3.fromRGB(26, 26, 32)
    content.BorderSizePixel = 0
    content.ScrollBarThickness = 4
    content.AutomaticCanvasSize = Enum.AutomaticSize.Y
    content.CanvasSize = UDim2.new(0, 0, 0, 0)
    content.Parent = mainFrame

    local dragging, dragStart, startPos
    titleBar.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = mainFrame.Position
        end
    end)
    titleBar.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)
    UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            mainFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)

    local tabs = {}
    local tabButtons = {}
    local function showTab(name)
        for _, t in ipairs(tabs) do t.frame.Visible = (t.name == name) end
        for _, b in ipairs(tabButtons) do
            b.BackgroundColor3 = (b.Name == name) and Color3.fromRGB(70, 90, 130) or Color3.fromRGB(35, 35, 42)
        end
    end

    local function makeControl(parent, h)
        local f = Instance.new("TextButton")
        f.Size = UDim2.new(1, 0, 0, h or 28)
        f.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
        f.TextColor3 = Color3.fromRGB(245, 245, 250)
        f.Font = Enum.Font.SourceSans
        f.TextSize = 13
        f.AutoButtonColor = true
        f.Parent = parent
        local cc = Instance.new("UICorner") cc.CornerRadius = UDim.new(0, 4) cc.Parent = f
        return f
    end

    local function makeDescLabel(parent, text)
        if not text or text == "" then return end
        local l = Instance.new("TextLabel")
        l.Size = UDim2.new(1, 0, 0, 16)
        l.BackgroundTransparency = 1
        l.TextColor3 = Color3.fromRGB(140, 140, 160)
        l.Font = Enum.Font.SourceSansItalic
        l.TextSize = 11
        l.TextXAlignment = Enum.TextXAlignment.Left
        l.Text = "  " .. text
        l.Parent = parent
    end

    local Shim = {}
    function Shim:MakeWindow(opts)
        local window = {}
        function window:MakeTab(tOpts)
            local tab = { name = tOpts.Title }
            local tb = Instance.new("TextButton")
            tb.Name = tOpts.Title
            tb.Size = UDim2.new(0, 80, 1, 0)
            tb.BackgroundColor3 = Color3.fromRGB(35, 35, 42)
            tb.TextColor3 = Color3.fromRGB(220, 220, 230)
            tb.Font = Enum.Font.SourceSans
            tb.TextSize = 11
            tb.Text = tOpts.Title
            tb.Parent = tabBar
            tb.MouseButton1Click:Connect(function() showTab(tOpts.Title) end)
            table.insert(tabButtons, tb)
            local tf = Instance.new("Frame")
            tf.Size = UDim2.new(1, 0, 1, 0)
            tf.BackgroundTransparency = 1
            tf.Visible = false
            tf.Parent = content
            local tfl = Instance.new("UIListLayout")
            tfl.Padding = UDim.new(0, 4)
            tfl.Parent = tf
            tab.frame = tf

            function tab:AddParagraph(pOpts)
                local p = Instance.new("TextLabel")
                p.Size = UDim2.new(1, 0, 0, 32)
                p.BackgroundTransparency = 1
                p.TextColor3 = Color3.fromRGB(200, 200, 220)
                p.Font = Enum.Font.SourceSans
                p.TextSize = 12
                p.TextXAlignment = Enum.TextXAlignment.Left
                p.TextYAlignment = Enum.TextYAlignment.Top
                p.TextWrapped = true
                p.Text = (pOpts.Title or "") .. (pOpts.Description and (": " .. pOpts.Description) or "")
                p.Parent = tf
                return { Set = function(self, o) p.Text = (o.Title or "") .. (o.Description and (": " .. o.Description) or "") end }
            end

            function tab:AddSection(sOpts)
                makeDescLabel(tf, sOpts.Description)
                local s = Instance.new("TextLabel")
                s.Size = UDim2.new(1, 0, 0, 22)
                s.BackgroundColor3 = Color3.fromRGB(30, 30, 38)
                s.TextColor3 = Color3.fromRGB(255, 200, 100)
                s.Font = Enum.Font.SourceSansBold
                s.TextSize = 13
                s.TextXAlignment = Enum.TextXAlignment.Left
                s.Text = "  " .. (sOpts.Title or "")
                s.Parent = tf
            end

            function tab:AddButton(bOpts)
                makeDescLabel(tf, bOpts.Description)
                local b = makeControl(tf, 28)
                b.Text = bOpts.Title
                b.MouseButton1Click:Connect(function() bOpts.Callback() end)
            end

            function tab:AddToggle(tOpts)
                makeDescLabel(tf, tOpts.Description)
                local state = tOpts.Default or false
                local b = makeControl(tf, 28)
                local function refresh()
                    b.Text = tOpts.Title .. ": " .. (state and "ON" or "OFF")
                    b.BackgroundColor3 = state and Color3.fromRGB(40, 100, 60) or Color3.fromRGB(38, 38, 46)
                end
                refresh()
                b.MouseButton1Click:Connect(function()
                    state = not state
                    refresh()
                    tOpts.Callback(state)
                end)
            end

            function tab:AddSlider(sOpts)
                makeDescLabel(tf, sOpts.Description)
                local vals = {}
                local step = (sOpts.Max - sOpts.Min) / 10
                for i = 0, 10 do
                    table.insert(vals, math.floor(sOpts.Min + step * i))
                end
                local idx = 1
                for i, v in ipairs(vals) do
                    if v == sOpts.Default then
                        idx = i
                        break
                    end
                end
                local b = makeControl(tf, 28)
                local function refresh()
                    b.Text = sOpts.Title .. ": " .. tostring(vals[idx])
                end
                refresh()
                b.MouseButton1Click:Connect(function()
                    idx = idx % #vals + 1
                    refresh()
                    sOpts.Callback(vals[idx])
                end)
            end

            function tab:AddDropdown(dOpts)
                makeDescLabel(tf, dOpts.Description)
                local optsList = {}
                if dOpts.Values then
                    if type(dOpts.Values) == "table" then
                        for k, v in pairs(dOpts.Values) do
                            table.insert(optsList, type(k) == "number" and v or k)
                        end
                    end
                end
                if #optsList == 0 then optsList = { "(none)" } end
                local sel = dOpts.Default or optsList[1]
                local b = makeControl(tf, 28)
                local function refresh()
                    b.Text = (dOpts.Title or "") .. ": " .. tostring(sel):sub(1, 40)
                end
                refresh()
                b.MouseButton1Click:Connect(function()
                    local i = table.find(optsList, sel) or 0
                    i = i % #optsList + 1
                    sel = optsList[i]
                    refresh()
                    dOpts.Callback(sel)
                end)
                return {
                    Refresh = function(self, newList, _)
                        optsList = newList or {}
                        if #optsList == 0 then optsList = { "(none)" } end
                        sel = optsList[1]
                        refresh()
                    end
                }
            end

            function tab:AddInput(iOpts)
                makeDescLabel(tf, iOpts.Description)
                local box = Instance.new("TextBox")
                box.Size = UDim2.new(1, 0, 0, 28)
                box.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
                box.TextColor3 = Color3.fromRGB(245, 245, 250)
                box.Font = Enum.Font.SourceSans
                box.TextSize = 13
                box.PlaceholderText = iOpts.Placeholder or ""
                box.Text = iOpts.Default or ""
                box.Parent = tf
                local cc = Instance.new("UICorner") cc.CornerRadius = UDim.new(0, 4) cc.Parent = box
                box.FocusLost:Connect(function() iOpts.Callback(box.Text) end)
            end

            table.insert(tabs, tab)
            if #tabs == 1 then showTab(tab.name) end
            return tab
        end
        return window
    end

    function Shim:Notify(nOpts)
        local notif = Instance.new("Frame")
        notif.Size = UDim2.new(0, 240, 0, 50)
        notif.Position = UDim2.new(1, -260, 1, -70)
        notif.BackgroundColor3 = Color3.fromRGB(20, 20, 30)
        notif.Parent = screenGui
        local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, 6) c.Parent = notif
        local t = Instance.new("TextLabel")
        t.Size = UDim2.new(1, -12, 0, 18)
        t.Position = UDim2.new(0, 6, 0, 4)
        t.BackgroundTransparency = 1
        t.TextColor3 = Color3.fromRGB(255, 200, 100)
        t.Font = Enum.Font.SourceSansBold
        t.TextSize = 14
        t.TextXAlignment = Enum.TextXAlignment.Left
        t.Text = nOpts.Title or ""
        t.Parent = notif
        local b = Instance.new("TextLabel")
        b.Size = UDim2.new(1, -12, 0, 24)
        b.Position = UDim2.new(0, 6, 0, 22)
        b.BackgroundTransparency = 1
        b.TextColor3 = Color3.fromRGB(220, 220, 220)
        b.Font = Enum.Font.SourceSans
        b.TextSize = 12
        b.TextXAlignment = Enum.TextXAlignment.Left
        b.TextWrapped = true
        b.Text = nOpts.Content or ""
        b.Parent = notif
        task.delay(nOpts.Time or 4, function() notif:Destroy() end)
    end

    function Shim:Init() end
    function Shim:Destroy() pcall(function() screenGui:Destroy() end) end
    UI = Shim
end

-- ============== CONFIG ==============

local CFG = {
    frameBudgetMS   = 8,
    maxInstances    = 5000000,
    decompRetries   = 2,
    decompWait      = 1,
    saveBytecode    = true,
    maxBytecodeDump = 50000,
    maxSourceChars  = 500000,
    scanCoreGui     = true,
    scanBackpack    = true,
    useExecDiscovery = true,
    yieldChunk       = 10,
    maxScripts      = 0,
    skipWorkspace   = false,
    wsDepthLimit     = 5,
    -- v19 NEW
    useGcWalk        = true,
    gcFunctionCap    = 5000,
    useEnvDump       = true,
    filterGarbage    = true,
    parallelDecompile = true,
    parallelCap      = 4,
    inferRemoteArgs  = true,
    saveJson         = true,
}

-- ============== STATE ==============

local State = {
    results = {},
    hashes = {},
    remotes = {events = {}, functions = {}, bindables = {}, bindableFuncs = {}},
    objects = {prompts = {}, clickDetectors = {}, humanoids = {}, spawns = {}, values = {}, players = {}, tools = {}},
    assets  = {sounds = {}, animations = {}},
    acDetections = {},
    bdDetections = {},
    webhookHits = {},
    requireMap = {},
    obfuscators = {},           -- v19
    remoteArgPatterns = {},     -- v19
    envDumps = {},              -- v19
    gcFunctions = {},           -- v19
    scriptTypes = {Script = 0, LocalScript = 0, ModuleScript = 0, CoreScript = 0, Dynamic = 0, GCFunction = 0},
    stats = {
        total = 0, source = 0, bytecode = 0, needDecomp = 0, failed = 0, deduped = 0,
        instancesWalked = 0, containersFailed = 0,
        execDiscovered = 0, gcDiscovered = 0, envDumped = 0, garbageFiltered = 0, obfuscated = 0,
    },
    scanning = false,
    lastScan = nil,
    lastFingerprint = nil,
    lastGenre = nil,
    lastExport = nil,
    lastJson = nil,
}

-- ============== UTILITY ==============

local function quickHash(str)
    if not str then return "nil" end
    local h = 5381
    for i = 1, #str do
        h = (h * 33 + string.byte(str, i)) % 0x100000000
    end
    return string.format("%08x", h)
end

local function isGarbageSource(src)
    if not src or #src < 20 then return true end
    local sample = math.min(#src, 500)
    local printable = 0
    for i = 1, sample do
        local b = string.byte(src, i)
        if (b >= 32 and b < 127) or b == 10 or b == 9 or b == 13 then
            printable = printable + 1
        end
    end
    return (printable / sample) < 0.7
end

local function detectObfuscator(bc)
    if not bc or #bc < 16 then return nil end
    if bc:find("Luraph", 1, true) then return "Luraph" end
    if bc:find("Moonsec", 1, true) then return "Moonsec" end
    if bc:find("IronBrew", 1, true) then return "IronBrew" end
    if bc:find("PSU", 1, true) then return "PSU" end
    -- structural: modified Luau header
    if bc:sub(1, 4) == "\x1bLua" then
        local vb = bc:byte(5)
        if vb and vb > 5 then return "ModifiedLuau" end
    end
    -- high entropy check
    local sample = math.min(#bc, 1024)
    local unique = {}
    local count = 0
    for i = 1, sample do
        local b = bc:byte(i)
        if not unique[b] then
            unique[b] = true
            count = count + 1
        end
    end
    if count > sample * 0.85 then return "HighEntropy" end
    return nil
end

local junkValueNames = {
    OriginalSize = true,
    OriginalPosition = true,
    AvatarPartScaleType = true
}

-- ============== CONTAINER LIST (v19 fixed) ==============

local function getContainers()
    local list = {}
    local function tryAdd(svc)
        pcall(function()
            local s = game:GetService(svc)
            if s then list[#list + 1] = s end
        end)
    end
    if not CFG.skipWorkspace then tryAdd("Workspace") end
    tryAdd("ReplicatedStorage")
    tryAdd("ReplicatedFirst")
    tryAdd("StarterGui")
    tryAdd("StarterPack")
    tryAdd("StarterPlayer")
    tryAdd("Lighting")
    tryAdd("SoundService")
    tryAdd("Teams")
    tryAdd("Players")
    tryAdd("RobloxReplicatedStorage")
    -- NOTE: ServerScriptService / ServerStorage removed — client-empty, waste of cycles

    pcall(function()
        if LocalPlayer:FindFirstChild("PlayerScripts") then
            list[#list + 1] = LocalPlayer.PlayerScripts
        end
    end)
    pcall(function()
        if LocalPlayer:FindFirstChild("PlayerGui") then
            list[#list + 1] = LocalPlayer.PlayerGui
        end
    end)
    if CFG.scanBackpack then
        pcall(function()
            if LocalPlayer:FindFirstChild("Backpack") then
                list[#list + 1] = LocalPlayer.Backpack
            end
        end)
    end
    if CFG.scanCoreGui then
        tryAdd("CoreGui")
        tryAdd("CorePackages")
    end
    return list
end

-- ============== SCRIPT ENTRY / CLASSIFY ==============

local function classifyScript(cls)
    if cls == "Script" then return "Script"
    elseif cls == "LocalScript" then return "LocalScript"
    elseif cls == "ModuleScript" then return "ModuleScript"
    elseif cls == "CoreScript" then return "CoreScript"
    elseif cls == "GCFunction" then return "GCFunction"
    else return "Dynamic" end
end

local function addScriptEntry(path, name, className, inst, scriptTypeOverride)
    local hash = quickHash(path .. "|" .. className)
    if State.hashes[hash] then
        State.stats.deduped = State.stats.deduped + 1
        return false
    end
    State.hashes[hash] = true
    local scriptType = scriptTypeOverride or classifyScript(className)
    State.scriptTypes[scriptType] = (State.scriptTypes[scriptType] or 0) + 1
    table.insert(State.results, {
        path = path,
        name = name,
        className = className,
        scriptType = scriptType,
        inst = inst,
        source = "",
        bytecode = "",
        size = 0,
        status = "PENDING",
        obfuscator = nil,
    })
    State.stats.total = #State.results
    return true
end

-- ============== UNIFIED WALK ==============

local function unifiedWalk()
    State.results = {}
    State.hashes = {}
    State.remotes = {events = {}, functions = {}, bindables = {}, bindableFuncs = {}}
    State.objects = {prompts = {}, clickDetectors = {}, humanoids = {}, spawns = {}, values = {}, players = {}, tools = {}}
    State.assets  = {sounds = {}, animations = {}}
    State.scriptTypes = {Script = 0, LocalScript = 0, ModuleScript = 0, CoreScript = 0, Dynamic = 0, GCFunction = 0}
    State.stats.instancesWalked = 0
    State.stats.containersFailed = 0
    State.stats.total = 0
    State.stats.execDiscovered = 0
    State.stats.gcDiscovered = 0

    local remoteHashes = {}
    local valueHashes = {}
    local objHashes = {}

    local budget = CFG.frameBudgetMS / 1000
    local frameStart = os.clock()
    local yieldCounter = 0
    local function maybeYield()
        yieldCounter = yieldCounter + 1
        if yieldCounter >= CFG.yieldChunk or (os.clock() - frameStart) >= budget then
            task.wait()
            frameStart = os.clock()
            yieldCounter = 0
        end
    end

    local wsSvc = game:GetService("Workspace")

    for _, container in ipairs(getContainers()) do
        if not State.scanning then break end
        local isWorkspace = container == wsSvc
        local ok, err = pcall(function()
            local stack = {{node = container, depth = 0}}
            while #stack > 0 do
                if not State.scanning then return end
                if State.stats.instancesWalked >= CFG.maxInstances then return end

                local item = table.remove(stack)
                local node = item.node
                local depth = item.depth
                if isWorkspace and CFG.wsDepthLimit > 0 and depth >= CFG.wsDepthLimit then
                    maybeYield()
                    continue
                end
                local gotKids, children = pcall(node.GetChildren, node)
                if not gotKids then
                    maybeYield()
                else
                    for _, inst in ipairs(children) do
                        State.stats.instancesWalked = State.stats.instancesWalked + 1
                        local cls = inst.ClassName

                        if cls == "LocalScript" or cls == "Script" or cls == "ModuleScript" or cls == "CoreScript" then
                            table.insert(stack, {node = inst, depth = depth + 1})
                            local okPath, path = pcall(inst.GetFullName, inst)
                            if okPath then
                                addScriptEntry(path, inst.Name, cls, inst)
                            end
                        elseif cls == "RemoteEvent" then
                            local okP, p = pcall(inst.GetFullName, inst)
                            if okP and not remoteHashes[p] then
                                remoteHashes[p] = true
                                table.insert(State.remotes.events, {path = p, name = inst.Name, inst = inst})
                            end
                        elseif cls == "RemoteFunction" then
                            local okP, p = pcall(inst.GetFullName, inst)
                            if okP and not remoteHashes[p] then
                                remoteHashes[p] = true
                                table.insert(State.remotes.functions, {path = p, name = inst.Name, inst = inst})
                            end
                        elseif cls == "BindableEvent" then
                            local okP, p = pcall(inst.GetFullName, inst)
                            if okP and not remoteHashes[p] then
                                remoteHashes[p] = true
                                table.insert(State.remotes.bindables, {path = p, name = inst.Name})
                            end
                        elseif cls == "BindableFunction" then
                            local okP, p = pcall(inst.GetFullName, inst)
                            if okP and not remoteHashes[p] then
                                remoteHashes[p] = true
                                table.insert(State.remotes.bindableFuncs, {path = p, name = inst.Name})
                            end
                        elseif cls == "ProximityPrompt" then
                            local okP, p = pcall(inst.GetFullName, inst)
                            if okP and not objHashes[p] then
                                objHashes[p] = true
                                table.insert(State.objects.prompts, {path = p, name = inst.Name})
                            end
                        elseif cls == "ClickDetector" then
                            local okP, p = pcall(inst.GetFullName, inst)
                            if okP and not objHashes[p] then
                                objHashes[p] = true
                                table.insert(State.objects.clickDetectors, {path = p, name = inst.Name})
                            end
                        elseif cls == "SpawnLocation" then
                            local okP, p = pcall(inst.GetFullName, inst)
                            if okP and not objHashes[p] then
                                objHashes[p] = true
                                local okPos, pos = pcall(function() return tostring(inst.Position) end)
                                table.insert(State.objects.spawns, {path = p, pos = okPos and pos or "?"})
                            end
                        elseif cls == "Tool" then
                            local okP, p = pcall(inst.GetFullName, inst)
                            if okP and not objHashes[p] then
                                objHashes[p] = true
                                local tip = ""
                                pcall(function() tip = tostring(inst.ToolTip) end)
                                table.insert(State.objects.tools, {path = p, name = inst.Name, tip = tip})
                            end
                            table.insert(stack, {node = inst, depth = depth + 1})
                        elseif cls == "IntValue" or cls == "NumberValue" or cls == "StringValue"
                            or cls == "BoolValue" or cls == "ObjectValue" then
                            if not junkValueNames[inst.Name] then
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP and not valueHashes[p] then
                                    valueHashes[p] = true
                                    local entry = {path = p, class = cls}
                                    pcall(function() entry.val = tostring(inst.Value):sub(1, 120) end)
                                    table.insert(State.objects.values, entry)
                                end
                            end
                        elseif cls == "Sound" then
                            local okP, p = pcall(inst.GetFullName, inst)
                            if okP and not objHashes[p] then
                                objHashes[p] = true
                                local id = ""
                                pcall(function() id = tostring(inst.SoundId) end)
                                table.insert(State.assets.sounds, {path = p, id = id})
                            end
                        elseif cls == "Animation" then
                            local okP, p = pcall(inst.GetFullName, inst)
                            if okP and not objHashes[p] then
                                objHashes[p] = true
                                local id = ""
                                pcall(function() id = tostring(inst.AnimationId) end)
                                table.insert(State.assets.animations, {path = p, id = id})
                            end
                        elseif cls == "Model" then
                            local plr = Players:GetPlayerFromCharacter(inst)
                            if plr then
                                local okP, p = pcall(inst.GetFullName, inst)
                                if okP and not objHashes[p] then
                                    objHashes[p] = true
                                    local hum = inst:FindFirstChildOfClass("Humanoid")
                                    local root = inst:FindFirstChild("HumanoidRootPart") or inst.PrimaryPart
                                    local posStr = "?"
                                    if root then
                                        pcall(function()
                                            posStr = string.format("%.1f, %.1f, %.1f", root.Position.X, root.Position.Y, root.Position.Z)
                                        end)
                                    end
                                    table.insert(State.objects.players, {
                                        name = plr.Name, displayName = plr.DisplayName, userId = plr.UserId,
                                        path = p, hp = hum and hum.Health or 0, mhp = hum and hum.MaxHealth or 0,
                                        ws = hum and hum.WalkSpeed or 0, pos = posStr
                                    })
                                end
                            else
                                local hum = inst:FindFirstChildOfClass("Humanoid")
                                if hum then
                                    local okP, p = pcall(inst.GetFullName, inst)
                                    if okP and not objHashes[p] then
                                        objHashes[p] = true
                                        local root = inst:FindFirstChild("HumanoidRootPart") or inst.PrimaryPart
                                        local px, py, pz
                                        if root then
                                            pcall(function() px, py, pz = root.Position.X, root.Position.Y, root.Position.Z end)
                                        end
                                        table.insert(State.objects.humanoids, {
                                            path = p, name = inst.Name, hp = hum.Health, mhp = hum.MaxHealth,
                                            ws = hum.WalkSpeed, px = px, py = py, pz = pz
                                        })
                                    end
                                end
                            end
                            table.insert(stack, {node = inst, depth = depth + 1})
                        else
                            table.insert(stack, {node = inst, depth = depth + 1})
                        end
                        maybeYield()
                    end
                end
            end
        end)

        if not ok then
            State.stats.containersFailed = State.stats.containersFailed + 1
            warn("[Phantom] container walk failed: " .. tostring(err))
        end
        task.wait()
    end

    State.stats.total = #State.results
end

-- ============== EXECUTOR DISCOVERY (v19 fixed) ==============

local function discoverExecutorScripts()
    if not CFG.useExecDiscovery then return end
    local before = #State.results

    if getscripts then
        pcall(function()
            local all = getscripts()
            if type(all) == "table" then
                local discCount = 0
                for _, s in ipairs(all) do
                    if not State.scanning then break end
                    discCount = discCount + 1
                    if discCount % 25 == 0 then task.wait() end
                    if typeof(s) == "Instance" and (s:IsA("LocalScript") or s:IsA("Script") or s:IsA("ModuleScript") or s.ClassName == "CoreScript") then
                        local okPath, path = pcall(s.GetFullName, s)
                        if okPath then
                            local cls = s.ClassName
                            local inTree = false
                            pcall(function() inTree = s:IsDescendantOf(game) end)
                            if not inTree then
                                path = "[DYNAMIC] " .. path
                                cls = "Dynamic"
                            end
                            addScriptEntry(path, s.Name, cls, s)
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
                local n = 0
                for _, m in ipairs(mods) do
                    if not State.scanning then break end
                    n = n + 1
                    if n % 25 == 0 then task.wait() end
                    if typeof(m) == "Instance" then
                        local okPath, path = pcall(m.GetFullName, m)
                        if okPath then
                            local inTree = false
                            pcall(function() inTree = m:IsDescendantOf(game) end)
                            if not inTree then
                                path = "[LOADED-MODULE] " .. path
                            end
                            addScriptEntry(path, m.Name, m.ClassName, m)
                        end
                    end
                end
            end
        end)
    end

    -- v19 FIX: proper thread handling
    if getrunningScripts then
        pcall(function()
            local running = getrunningScripts()
            if type(running) ~= "table" then return end
            for idx, r in ipairs(running) do
                if not State.scanning then break end
                if idx % 25 == 0 then task.wait() end

                if typeof(r) == "Instance" then
                    local okPath, path = pcall(r.GetFullName, r)
                    if okPath then
                        addScriptEntry("[RUNNING] " .. path, r.Name, r.ClassName, r)
                    end
                elseif type(r) == "thread" then
                    -- v19 FIX: threads are type "thread", not "table"
                    local info = "?"
                    if debuginfo then
                        local ok, i = pcall(debuginfo, r, "s")
                        if ok and i then info = tostring(i) end
                    end
                    local path = "[THREAD] " .. info
                    local h = quickHash(path .. "|GCFunction")
                    if not State.hashes[h] then
                        State.hashes[h] = true
                        table.insert(State.results, {
                            path = path, name = "thread", className = "GCFunction",
                            scriptType = "GCFunction",
                            inst = nil, source = "", bytecode = "", size = 0,
                            status = "RUNTIME-THREAD"
                        })
                        State.scriptTypes.GCFunction = State.scriptTypes.GCFunction + 1
                        State.stats.total = #State.results
                    end
                elseif type(r) == "table" then
                    -- some executors wrap threads in tables with .Name
                    local name = r.Name or r.name or ("[thread-" .. idx .. "]")
                    local path = "[RUNNING] " .. tostring(name)
                    local h = quickHash(path .. "|GCFunction")
                    if not State.hashes[h] then
                        State.hashes[h] = true
                        table.insert(State.results, {
                            path = path, name = name, className = "GCFunction",
                            scriptType = "GCFunction",
                            inst = nil, source = "", bytecode = "", size = 0,
                            status = "RUNTIME-THREAD"
                        })
                        State.scriptTypes.GCFunction = State.scriptTypes.GCFunction + 1
                        State.stats.total = #State.results
                    end
                end
            end
        end)
    end

    State.stats.execDiscovered = #State.results - before
    if State.stats.execDiscovered > 0 then
        print("[Phantom v19] executor discovery found " .. State.stats.execDiscovered .. " additional scripts")
    end
end

-- ============== v19 NEW: GETGC WALK ==============

local function gcWalk()
    if not CFG.useGcWalk or not getgc then return end
    local before = #State.results
    local seenSources = {}
    local count = 0
    local capped = 0

    pcall(function()
        local gc = getgc(true) or getgc()
        if type(gc) ~= "table" then return end
        for _, obj in ipairs(gc) do
            if not State.scanning then break end
            if capped >= CFG.gcFunctionCap then break end
            count = count + 1
            if count % 100 == 0 then task.wait() end

            if type(obj) == "function" and debuginfo then
                local ok, src = pcall(debuginfo, obj, "s")
                if ok and src and type(src) == "string" and #src > 0 then
                    if not seenSources[src] then
                        seenSources[src] = true
                        capped = capped + 1
                        local hash = quickHash("gc|" .. src)
                        if not State.hashes[hash] then
                            State.hashes[hash] = true
                            table.insert(State.results, {
                                path = "[GC] " .. src,
                                name = "gc-fn",
                                className = "GCFunction",
                                scriptType = "GCFunction",
                                inst = nil,
                                fn = obj,
                                source = "",
                                bytecode = "",
                                size = 0,
                                status = "GC-FUNCTION",
                            })
                            State.scriptTypes.GCFunction = State.scriptTypes.GCFunction + 1
                            State.stats.total = #State.results
                            table.insert(State.gcFunctions, {fn = obj, source = src})
                        end
                    end
                end
            end
        end
    end)

    State.stats.gcDiscovered = #State.results - before
    if State.stats.gcDiscovered > 0 then
        print("[Phantom v19] getgc walk found " .. State.stats.gcDiscovered .. " unique functions")
    end
end

-- ============== v19 NEW: GETSENV WALK ==============

local function envWalk()
    if not CFG.useEnvDump or not getsenv then return end
    local before = State.stats.envDumped
    for i, r in ipairs(State.results) do
        if not State.scanning then break end
        if i % 50 == 0 then task.wait() end
        if r.inst and (r.scriptType == "ModuleScript" or r.scriptType == "LocalScript") then
            local ok, env = pcall(getsenv, r.inst)
            if ok and type(env) == "table" then
                local dump = {}
                local n = 0
                for k, v in pairs(env) do
                    n = n + 1
                    if n > 200 then break end
                    local vt = type(v)
                    local repr = vt
                    if vt == "string" or vt == "number" or vt == "boolean" then
                        repr = tostring(v):sub(1, 120)
                    elseif vt == "function" then
                        repr = "function"
                    elseif vt == "table" then
                        repr = "table"
                    elseif vt == "userdata" then
                        repr = "userdata"
                    end
                    dump[tostring(k)] = repr
                end
                r.envDump = dump
                State.stats.envDumped = State.stats.envDumped + 1
            end
        end
    end
    print("[Phantom v19] env dumped for " .. (State.stats.envDumped - before) .. " scripts")
end

-- ============== SOURCE GRAB (v19: garbage filter + obf detection) ==============

local function grabSources()
    State.stats.source = 0
    State.stats.bytecode = 0
    State.stats.needDecomp = 0
    State.stats.failed = 0
    State.stats.garbageFiltered = 0
    State.stats.obfuscated = 0

    for i, r in ipairs(State.results) do
        if not State.scanning then break end
        if CFG.maxScripts > 0 and i > CFG.maxScripts then
            UI:Notify({ Title = "Source cap", Content = "Stopped at " .. CFG.maxScripts, Time = 3 })
            break
        end
        local s = r.inst
        if s and s.Parent then
            local got = false
            if getsrc then
                local ok, src = pcall(getsrc, s)
                if ok and type(src) == "string" and #src > 0 then
                    if CFG.filterGarbage and isGarbageSource(src) then
                        r.status = "GARBAGE"
                        State.stats.garbageFiltered = State.stats.garbageFiltered + 1
                        got = true
                    else
                        r.source = src
                        r.size = #src
                        r.status = "SOURCE"
                        State.stats.source = State.stats.source + 1
                        got = true
                    end
                end
            end
            if not got and getscriptbytecode then
                local ok, bc = pcall(getscriptbytecode, s)
                if ok and type(bc) == "string" and #bc > 0 then
                    r.bytecode = bc
                    r.status = "BYTECODE"
                    State.stats.bytecode = State.stats.bytecode + 1
                    got = true
                    local obf = detectObfuscator(bc)
                    if obf then
                        r.obfuscator = obf
                        State.stats.obfuscated = State.stats.obfuscated + 1
                        table.insert(State.obfuscators, {script = r.path, type = obf})
                    end
                end
            end
            if not got then
                r.status = "NODECOMP"
                State.stats.needDecomp = State.stats.needDecomp + 1
            end
        else
            if r.status ~= "RUNTIME-THREAD" and r.status ~= "GC-FUNCTION" then
                r.status = "GONE"
                State.stats.failed = State.stats.failed + 1
            end
        end

        task.wait()
        if i % 50 == 0 then
            UI:Notify({ Title = "Progress", Content = "sources: " .. i .. "/" .. #State.results, Time = 1 })
        end
    end
end

-- ============== DECOMPILE (v19: parallel option) ==============

local function decompileOne(entry)
    if not decompile then return false end
    local inst = entry.inst
    if not inst or not inst.Parent then return false end
    for _ = 1, CFG.decompRetries do
        local ok, r = pcall(decompile, inst)
        if ok and type(r) == "string" and #r > 0 then
            if CFG.filterGarbage and isGarbageSource(r) then
                entry.status = "GARBAGE"
                State.stats.garbageFiltered = State.stats.garbageFiltered + 1
                if State.stats.needDecomp > 0 then
                    State.stats.needDecomp = State.stats.needDecomp - 1
                end
                return true
            end
            entry.source = r
            entry.size = #r
            entry.status = "SOURCE"
            entry.bytecode = ""
            if State.stats.needDecomp > 0 then
                State.stats.needDecomp = State.stats.needDecomp - 1
            end
            State.stats.source = State.stats.source + 1
            return true
        end
    end
    return false
end

local function decompileAllRemaining()
    local targets = {}
    for _, r in ipairs(State.results) do
        if r.status == "NODECOMP" and r.inst and r.inst.Parent then
            table.insert(targets, r)
        end
    end
    if #targets == 0 then return end

    if CFG.parallelDecompile and task and task.spawn then
        local queue = {}
        for _, t in ipairs(targets) do queue[#queue + 1] = t end
        local active = 0
        local function processNext()
            if not State.scanning then return end
            if #queue == 0 then return end
            if active >= CFG.parallelCap then return end
            active = active + 1
            local r = table.remove(queue, 1)
            task.spawn(function()
                local ok = decompileOne(r)
                if not ok then
                    r.status = "FAILED"
                    State.stats.failed = State.stats.failed + 1
                end
                active = active - 1
                processNext()
            end)
        end
        for _ = 1, CFG.parallelCap do processNext() end
    else
        for _, r in ipairs(targets) do
            if not State.scanning then break end
            local ok = decompileOne(r)
            if not ok then
                r.status = "FAILED"
                State.stats.failed = State.stats.failed + 1
            end
            task.wait()
        end
    end
end

-- ============== SECURITY SCAN ==============

local function scanSecurity()
    State.acDetections = {}
    State.bdDetections = {}
    State.webhookHits = {}
    State.requireMap = {}

    local acPatterns = {
        "anticheat", "anti-cheat", "exploit", "detect", "flag", "tamper", "noclip",
        "speedhack", "kick", "crash", "rejoin", "ban", "teleport", "fly", "godmode",
        "infinite jump", "walkspeed", "jumppower", "hipheight", "antiexploit",
        "gotchildren", "getchildren", "fireserver", "invokeserver", "characteradded",
        "walkonwalls", "instantteleport", "server sided check", "clientcheck",
        "aimbot", "esp", "wallhack", "silentaim", "triggerbot",
    }
    local bdPatterns = {
        "loadstring(game:httpget", "require(", "backdoor", "getfenv(", "setfenv(", "getgenv(",
        "loadstring(", "httpget(", "httpservice:jsondecode", "scripts serviced",
        "setclipboard", "writefile", "readfile", "loadfile",
    }
    local webhookPatterns = {
        "discord.com/api/webhooks", "discordapp.com/api/webhooks", "webhook",
        "discord.com/api/v9/webhooks", "discord.com/api/v10/webhooks",
        "discord.com/api/v11/webhooks", "discord.com/api/v12/webhooks",
    }

    for si, r in ipairs(State.results) do
        if r.source and #r.source > 0 and r.status == "SOURCE" then
            local lines = {}
            for line in (r.source .. "\n"):gmatch("(.-)\n") do
                table.insert(lines, line)
            end
            for li, line in ipairs(lines) do
                local ll = line:lower()
                for _, pat in ipairs(acPatterns) do
                    if ll:find(pat, 1, true) then
                        table.insert(State.acDetections, {script = r.path, line = li, pattern = pat, text = line:gsub("^%s+", ""):sub(1, 100)})
                        break
                    end
                end
                for _, pat in ipairs(bdPatterns) do
                    if ll:find(pat, 1, true) then
                        table.insert(State.bdDetections, {script = r.path, line = li, pattern = pat, text = line:gsub("^%s+", ""):sub(1, 100)})
                        break
                    end
                end
                for _, pat in ipairs(webhookPatterns) do
                    if ll:find(pat, 1, true) then
                        table.insert(State.webhookHits, {script = r.path, line = li, pattern = pat, text = line:gsub("^%s+", ""):sub(1, 120)})
                        break
                    end
                end
                if ll:find("require(", 1, true) then
                    local arg = line:match("require%s*%(%s*(.-)%s*%)") or "?"
                    table.insert(State.requireMap, {script = r.path, target = arg:sub(1, 80)})
                end
            end
        end
        if si % 25 == 0 then task.wait() end
    end
end

-- ============== v19 NEW: REMOTE ARG INFERENCE ==============

local function inferRemoteArgs()
    if not CFG.inferRemoteArgs then return end
    State.remoteArgPatterns = {}

    local function extractArgs(text, startPos)
        -- text[startPos] is '(' -- find matching ')'
        local depth = 0
        local args = {}
        local buf = {}
        local i = startPos
        local started = false
        while i <= #text do
            local c = text:sub(i, i)
            if c == '(' then
                depth = depth + 1
                if depth == 1 then started = true; i = i + 1; continue end
            elseif c == ')' then
                depth = depth - 1
                if depth == 0 then
                    local s = table.concat(buf):gsub("^%s+", ""):gsub("%s+$", "")
                    if s ~= "" then table.insert(args, s) end
                    return args, i
                end
            elseif c == ',' and depth == 1 then
                local s = table.concat(buf):gsub("^%s+", ""):gsub("%s+$", "")
                if s ~= "" then table.insert(args, s) end
                buf = {}
                i = i + 1
                continue
            elseif c == '"' or c == "'" then
                -- consume string
                local quote = c
                local j = i + 1
                buf[#buf + 1] = c
                while j <= #text do
                    local cc = text:sub(j, j)
                    buf[#buf + 1] = cc
                    if cc == '\\' then
                        j = j + 1
                        buf[#buf + 1] = text:sub(j, j)
                    elseif cc == quote then
                        i = j
                        break
                    end
                    j = j + 1
                end
                i = i + 1
                continue
            end
            if started then buf[#buf + 1] = c end
            i = i + 1
        end
        return args, i
    end

    for si, r in ipairs(State.results) do
        if si % 20 == 0 then task.wait() end
        if r.source and r.status == "SOURCE" then
            local src = r.source
            local pos = 1
            while true do
                local fStart = src:find(":FireServer%s*%(", pos)
                local iStart = src:find(":InvokeServer%s*%(", pos)
                local eStart, method
                if fStart and (not iStart or fStart < iStart) then
                    eStart, method = fStart, "FireServer"
                    pos = fStart + #":FireServer"
                elseif iStart then
                    eStart, method = iStart, "InvokeServer"
                    pos = iStart + #":InvokeServer"
                else
                    break
                end
                local parenPos = src:find("%(", eStart)
                if parenPos then
                    local args = extractArgs(src, parenPos)
                    -- try to find which remote this call is on
                    -- scan back up to 200 chars for `:FireServer` receiver name
                    local before = src:sub(math.max(1, eStart - 200), eStart - 1)
                    local receiver = before:match("([%w_%.]+)%s*$") or "?"
                    -- try to find a remote path match in receivers
                    table.insert(State.remoteArgPatterns, {
                        script = r.path,
                        method = method,
                        receiver = receiver,
                        args = args,
                        argCount = #args,
                    })
                    pos = parenPos
                end
            end
        end
    end
    print("[Phantom v19] inferred " .. #State.remoteArgPatterns .. " remote call patterns")
end

-- ============== GENRE ==============

local function detectGenre()
    local corpus = ""
    for _, e in ipairs(State.remotes.events) do corpus = corpus .. e.path:lower() .. " " end
    for _, f in ipairs(State.remotes.functions) do corpus = corpus .. f.path:lower() .. " " end
    for _, v in ipairs(State.objects.values) do corpus = corpus .. v.path:lower() .. " " end

    local function countAll(keywords)
        local total = 0
        for _, kw in ipairs(keywords) do
            local _, c = corpus:gsub(kw, "")
            total = total + c
        end
        return total
    end

    local genres = {
        {name = "Tycoon / Simulator", kws = {"tycoon", "dropper", "collector", "rebirth", "prestige", "autofarm", "upgrade", "factory", "cash", "income", "plot"},
            advice = {"currency/income remotes are the target", "rebirth/upgrade remotes often have thin validation", "auto-farm = loop the collect remote with observed cooldown"}},
        {name = "Tower / Obby", kws = {"obby", "stage", "checkpoint", "tower", "parkour", "killbrick", "jumps", "floor"},
            advice = {"checkpoint remotes = skip-to-stage is classic", "killbricks client-editable visually", "stage values replicated = check values"}},
        {name = "Horror / Survival", kws = {"monster", "jumpscare", "night", "survive", "hide", "escape", "spawnmonster", "chase", "scary", "demon"},
            advice = {"ESP on monsters is main weapon", "door/escape remotes usually validate items", "monster paths/values may replicate"}},
        {name = "Shooter / Fighting", kws = {"gun", "shoot", "damage", "bullet", "weapon", "reload", "ammo", "health", "kill", "hit", "sword", "attack", "combat"},
            advice = {"hit/damage remotes ALWAYS validated in shooters", "weapon data often client-side = visual mods work", "ESP + name tags are the safe surface"}},
        {name = "Roleplay / Social", kws = {"house", "furniture", "job", "work", "roleplay", "adopt", "family", "money", "buy", "shop", "vehicle", "car", "eat", "perk", "skin"},
            advice = {"job/work remotes replicate real actions", "vehicle remotes often accept simple args", "furniture/building remotes usually validate ownership"}},
        {name = "Racing / Vehicle", kws = {"car", "vehicle", "race", "speed", "drive", "engine", "wheel", "crush", "drift", "chassis", "seat"},
            advice = {"vehicle physics often client-predicted", "race checkpoint remotes can be distance-validated", "vehicle stats replicated = free intel"}},
        {name = "Clicker / Incremental", kws = {"click", "tap", "mult", "multiplier", "pet", "egg", "hatch", "clicks", "cps", "energy"},
            advice = {"click remotes are the core loop", "pet hatch remotes validate currency server-side", "multiplier values client-visible = check for writable boosts"}},
        {name = "Social Hangout", kws = {"emote", "music", "boombox", "radio", "avatar", "vip", "social", "chat", "dance"},
            advice = {"mostly client-visual surface", "few exploit targets", "boombox/music remotes sometimes accept any id"}},
        {name = "Strategy / Building", kws = {"build", "place", "construct", "tile", "grid", "unit", "army", "war", "resource", "gather"},
            advice = {"placement remotes may validate terrain", "unit move/attack remotes are the loop", "resource values often client-visible"}},
        {name = "Adventure / RPG", kws = {"quest", "npc", "dialogue", "level", "xp", "skill", "magic", "spell", "inventory", "loot", "dungeon"},
            advice = {"quest remotes often validate progress server-side", "loot/drop values may be client-replicated", "skill cooldowns client-side = no-CD possible"}},
    }

    local best, bestScore = nil, 0
    for _, g in ipairs(genres) do
        local sig = countAll(g.kws)
        if sig > bestScore then
            best = g
            bestScore = sig
        end
    end

    if best and bestScore >= 3 then
        return {name = best.name, confidence = math.min(95, 40 + bestScore * 2), advice = best.advice}
    end
    return {name = "Unclassified / Hybrid", confidence = 30, advice = {"no strong genre signature", "run traffic capture to discover the loop"}}
end

-- ============== FINGERPRINT ==============

local function analyzeFingerprint()
    local fp = {
        tier = "TIER 1", tierName = "client-authoritative", confidence = 75,
        signals = {}, risks = {}, recommendations = {},
        clientAuthSignals = 0, serverAuthSignals = 0, obfuscationScore = 0, stateCount = 0
    }

    local statePatterns = {"cash", "coin", "money", "gem", "token", "point", "score", "level", "xp", "health", "ammo", "inventory", "gold", "credit", "wins", "currency"}
    local stateCount = 0
    for _, v in ipairs(State.objects.values) do
        local low = v.path:lower()
        for _, sp in ipairs(statePatterns) do
            if low:find(sp, 1, true) then
                stateCount = stateCount + 1
                break
            end
        end
    end
    fp.stateCount = stateCount

    local totalLen, totalRemotes, shortNames = 0, 0, 0
    for _, e in ipairs(State.remotes.events) do
        totalLen = totalLen + #e.name
        totalRemotes = totalRemotes + 1
        if #e.name <= 3 then shortNames = shortNames + 1 end
    end
    if totalRemotes > 0 then
        local avgLen = totalLen / totalRemotes
        if avgLen < 4 or (shortNames / totalRemotes) > 0.3 then
            fp.obfuscationScore = fp.obfuscationScore + 2
            table.insert(fp.signals, string.format("obfuscated remote naming (avg %.1f chars)", avgLen))
            table.insert(fp.risks, "PROFESSIONAL CODEBASE — assume all remotes validated")
        else
            table.insert(fp.signals, string.format("descriptive remote naming (avg %.1f chars)", avgLen))
            fp.clientAuthSignals = fp.clientAuthSignals + 1
        end
    end

    local total = State.stats.source + State.stats.bytecode + State.stats.needDecomp + State.stats.failed
    local srcRatio = total > 0 and (State.stats.source / total) or 0

    if srcRatio > 0.7 then
        fp.clientAuthSignals = fp.clientAuthSignals + 2
        table.insert(fp.signals, string.format("high source visibility (%.0f%% readable)", srcRatio * 100))
    elseif srcRatio < 0.3 and total > 0 then
        fp.serverAuthSignals = fp.serverAuthSignals + 3
        table.insert(fp.signals, string.format("low source visibility (%.0f%% readable)", srcRatio * 100))
    end

    if stateCount > 20 and srcRatio >= 0.3 then
        fp.clientAuthSignals = fp.clientAuthSignals + 2
        table.insert(fp.signals, stateCount .. " game-state values client-visible — likely writable")
    end

    if #State.webhookHits > 0 then
        table.insert(fp.risks, "GAME LOGS TO DISCORD WEBHOOKS")
        fp.serverAuthSignals = fp.serverAuthSignals + 1
    end

    if #State.acDetections > 20 then
        fp.serverAuthSignals = fp.serverAuthSignals + 2
        table.insert(fp.signals, #State.acDetections .. " anti-cheat pattern hits")
        table.insert(fp.risks, "STRONG AC SIGNATURE — expect validation on all remotes")
    elseif #State.acDetections > 0 then
        table.insert(fp.signals, #State.acDetections .. " anti-cheat pattern hits (mild)")
    end

    if #State.bdDetections > 0 then
        table.insert(fp.risks, "BACKDOOR PATTERNS DETECTED — possible server script injection")
    end

    if State.scriptTypes.CoreScript > 0 then
        table.insert(fp.signals, State.scriptTypes.CoreScript .. " CoreScripts found (Roblox internal)")
    end

    if State.scriptTypes.Dynamic > 0 then
        table.insert(fp.signals, State.scriptTypes.Dynamic .. " dynamically-loaded scripts (not in instance tree)")
        table.insert(fp.risks, "DYNAMIC SCRIPTS PRESENT — runtime-loaded code may bypass static analysis")
    end

    if State.scriptTypes.GCFunction > 0 then
        table.insert(fp.signals, State.scriptTypes.GCFunction .. " GC functions found (loadstring'd code)")
    end

    if #State.obfuscators > 0 then
        fp.serverAuthSignals = fp.serverAuthSignals + 1
        local counts = {}
        for _, o in ipairs(State.obfuscators) do
            counts[o.type] = (counts[o.type] or 0) + 1
        end
        local parts = {}
        for k, v in pairs(counts) do
            table.insert(parts, k .. ":" .. v)
        end
        table.insert(fp.signals, "obfuscators detected — " .. table.concat(parts, ", "))
        table.insert(fp.risks, "OBFUSCATED SCRIPTS — decompile unreliable on these")
    end

    local score = fp.serverAuthSignals - fp.clientAuthSignals
    if score >= 4 then
        fp.tier, fp.tierName, fp.confidence = "TIER 3", "server-auth + hardened", 85
        table.insert(fp.recommendations, "SAFE: TPs, ESP, fullbright, data browsers")
        table.insert(fp.recommendations, "AVOID: economy/damage remotes")
    elseif score >= 1 then
        fp.tier, fp.tierName, fp.confidence = "TIER 2", "hybrid validation", 70
        table.insert(fp.recommendations, "SAFE: movement, ESP, TPs, prompt automation")
        table.insert(fp.recommendations, "TEST-ON-ALT: any remote that spends/moves/creates")
    else
        fp.tier, fp.tierName, fp.confidence = "TIER 1", "client-authoritative", 75
        table.insert(fp.recommendations, "FULL SURFACE: value edits, remote firing, auto-farm")
    end

    return fp
end

-- ============== EXPORT BUILDER (v19: chunked, no freeze) ==============

local function fmtNPC(n)
    local posStr = "?"
    if n.px then posStr = string.format("%.1f, %.1f, %.1f", n.px, n.py, n.pz) end
    return string.format("%s | HP:%s/%s WS:%s | %s @ %s",
        n.name, tostring(n.hp), tostring(n.mhp), tostring(n.ws), n.path, posStr)
end

local function fmtPlayer(p)
    return string.format("%s (%s) | UserID:%d | HP:%s/%s WS:%s | %s @ %s",
        p.name, p.displayName, p.userId, tostring(p.hp), tostring(p.mhp), tostring(p.ws), p.path, p.pos)
end

local function buildExport(fp, genre)
    local buf = {}
    local function add(t) buf[#buf + 1] = t end

    add("==========================================")
    add("  PHANTOM SCANNER v19.0 EXPORT")
    add("==========================================")
    add("Game: " .. GameName)
    add("Place ID: " .. tostring(PlaceId))
    add("Date: " .. os.date("%Y-%m-%d %H:%M:%S"))
    add("Executor: " .. executorInfo)
    add("UI Library: " .. usingLib)
    add("Instances Walked: " .. State.stats.instancesWalked)
    add("Executor-Discovered: " .. State.stats.execDiscovered)
    add("GC-Discovered: " .. State.stats.gcDiscovered)
    add("Env Dumped: " .. State.stats.envDumped)
    add("Garbage Filtered: " .. State.stats.garbageFiltered)
    add("Obfuscated: " .. State.stats.obfuscated)
    add("")

    add("==================================================")
    add("  BRIEFING")
    add("==================================================")
    add("TIER: " .. fp.tier .. " — " .. fp.tierName .. " (" .. fp.confidence .. "%)")
    add("GENRE: " .. genre.name .. " (" .. genre.confidence .. "%)")
    add("")
    add("-- TIER SIGNALS --")
    for _, s in ipairs(fp.signals) do add("  * " .. s) end
    add("")
    add("-- RISKS --")
    if #fp.risks > 0 then
        for _, r in ipairs(fp.risks) do add("  ! " .. r) end
    else add("  none flagged") end
    add("")
    add("-- TIER APPROACH --")
    for _, rec in ipairs(fp.recommendations) do add("  > " .. rec) end
    add("")
    add("-- GENRE PLAYS --")
    for _, a in ipairs(genre.advice) do add("  + " .. a) end
    add("")
    add("-- NUMBERS --")
    add("  Scripts: " .. State.stats.total .. " | src:" .. State.stats.source .. " bc:" .. State.stats.bytecode .. " fail:" .. State.stats.failed)
    add("  Remotes: " .. #State.remotes.events .. "E / " .. #State.remotes.functions .. "F")
    add("  Players: " .. #State.objects.players .. " | NPCs: " .. #State.objects.humanoids)
    add("  Values: " .. #State.objects.values .. " | Items: " .. #State.objects.tools)
    add("  Prompts: " .. #State.objects.prompts .. " | Spawns: " .. #State.objects.spawns)
    add("")
    add("-- SCRIPT TYPES (v19) --")
    add("  Script (server): " .. State.scriptTypes.Script)
    add("  LocalScript (client): " .. State.scriptTypes.LocalScript)
    add("  ModuleScript (shared): " .. State.scriptTypes.ModuleScript)
    add("  CoreScript (Roblox internal): " .. State.scriptTypes.CoreScript)
    add("  Dynamic (runtime-loaded): " .. State.scriptTypes.Dynamic)
    add("  GCFunction (loadstring'd): " .. State.scriptTypes.GCFunction)
    add("")

    add("========== SECURITY ==========")
    add("--- Anti-Cheat Patterns (" .. #State.acDetections .. ") ---")
    for i, d in ipairs(State.acDetections) do
        if i > 100 then add("  ...more"); break end
        add("  " .. d.script .. " [line " .. d.line .. "] (" .. d.pattern .. "): " .. d.text)
    end
    add("")
    add("--- Backdoor/Loadstring (" .. #State.bdDetections .. ") ---")
    for i, d in ipairs(State.bdDetections) do
        if i > 100 then add("  ...more"); break end
        add("  " .. d.script .. " [line " .. d.line .. "] (" .. d.pattern .. "): " .. d.text)
    end
    add("")
    add("--- Webhooks (" .. #State.webhookHits .. ") ---")
    for i, d in ipairs(State.webhookHits) do
        if i > 50 then add("  ...more"); break end
        add("  " .. d.script .. " [line " .. d.line .. "]: " .. d.text)
    end
    add("")
    add("--- Obfuscators (" .. #State.obfuscators .. ") ---")
    for i, o in ipairs(State.obfuscators) do
        if i > 50 then add("  ...more"); break end
        add("  " .. o.script .. " -> " .. o.type)
    end
    add("")

    add("========== PLAYERS ==========")
    for _, p in ipairs(State.objects.players) do add(fmtPlayer(p)) end
    add("")

    add("========== REMOTES ==========")
    add("--- RemoteEvents (" .. #State.remotes.events .. ") ---")
    for _, e in ipairs(State.remotes.events) do add(e.path) end
    add("")
    add("--- RemoteFunctions (" .. #State.remotes.functions .. ") ---")
    for _, f in ipairs(State.remotes.functions) do add(f.path) end
    add("")
    add("--- BindableEvents (" .. #State.remotes.bindables .. ") ---")
    for _, b in ipairs(State.remotes.bindables) do add(b.path) end
    add("")
    add("--- BindableFunctions (" .. #State.remotes.bindableFuncs .. ") ---")
    for _, b in ipairs(State.remotes.bindableFuncs) do add(b.path) end
    add("")

    add("========== REMOTE CALL PATTERNS (inferred) ==========")
    for i, p in ipairs(State.remoteArgPatterns) do
        if i > 200 then add("  ...more"); break end
        add(string.format("[%s] %s.%s | args: %d | %s",
            p.script, p.receiver, p.method, p.argCount, table.concat(p.args, ", "):sub(1, 200)))
    end
    add("")

    add("========== OBJECTS ==========")
    add("--- ProximityPrompts (" .. #State.objects.prompts .. ") ---")
    for _, p in ipairs(State.objects.prompts) do add(p.path) end
    add("")
    add("--- ClickDetectors (" .. #State.objects.clickDetectors .. ") ---")
    for _, c in ipairs(State.objects.clickDetectors) do add(c.path) end
    add("")
    add("--- NPCs (" .. #State.objects.humanoids .. ") ---")
    for _, n in ipairs(State.objects.humanoids) do add(fmtNPC(n)) end
    add("")
    add("--- Items/Tools (" .. #State.objects.tools .. ") ---")
    for _, t in ipairs(State.objects.tools) do
        add(t.path .. (t.tip ~= "" and (" | tooltip: " .. t.tip) or ""))
    end
    add("")
    add("--- SpawnLocations (" .. #State.objects.spawns .. ") ---")
    for _, s in ipairs(State.objects.spawns) do add(s.path .. " @ " .. s.pos) end
    add("")
    add("--- Values (" .. #State.objects.values .. ") ---")
    for _, v in ipairs(State.objects.values) do
        add("[" .. v.class .. "] " .. v.path .. " = " .. tostring(v.val or "?"))
    end
    add("")

    add("========== ASSETS ==========")
    add("--- Sounds (" .. #State.assets.sounds .. ") ---")
    for _, s in ipairs(State.assets.sounds) do add(s.path .. " | " .. s.id) end
    add("")
    add("--- Animations (" .. #State.assets.animations .. ") ---")
    for _, a in ipairs(State.assets.animations) do add(a.path .. " | " .. a.id) end
    add("")

    add("========== SCRIPT SOURCES ==========")
    add("Total: " .. State.stats.total .. " | SOURCE:" .. State.stats.source .. " BYTECODE:" .. State.stats.bytecode .. " FAILED:" .. State.stats.failed)
    add("Types: Script=" .. State.scriptTypes.Script .. " Local=" .. State.scriptTypes.LocalScript .. " Module=" .. State.scriptTypes.ModuleScript .. " Core=" .. State.scriptTypes.CoreScript .. " Dynamic=" .. State.scriptTypes.Dynamic .. " GC=" .. State.scriptTypes.GCFunction)
    add("")
    for i, r in ipairs(State.results) do
        if i % 3 == 0 then task.wait() end
        add("--------------------------------------------------")
        add("[" .. i .. "/" .. State.stats.total .. "] " .. r.className .. " (" .. (r.scriptType or "?") .. ") | " .. r.path)
        add("STATUS: " .. r.status .. " | SIZE: " .. r.size .. (r.obfuscator and (" | OBF: " .. r.obfuscator) or ""))
        add("--------------------------------------------------")
        if r.status == "SOURCE" and #r.source > 0 then
            local src = r.source
            if #src > CFG.maxSourceChars then
                src = src:sub(1, CFG.maxSourceChars) .. "\n-- [TRUNCATED — full: " .. #r.source .. " chars]"
            end
            add(src)
        elseif r.status == "BYTECODE" and CFG.saveBytecode and #r.bytecode > 0 then
            local bc = r.bytecode
            if #bc > CFG.maxBytecodeDump then
                bc = bc:sub(1, CFG.maxBytecodeDump) .. "\n-- [BYTECODE TRUNCATED]"
            end
            add("-- BYTECODE:")
            add(bc)
        elseif r.status == "GARBAGE" then
            add("-- garbage source (filtered)")
        elseif r.status == "FAILED" then
            add("-- decompile failed")
        elseif r.status == "GONE" then
            add("-- script destroyed")
        elseif r.status == "RUNTIME-THREAD" then
            add("-- runtime thread (no instance)")
        elseif r.status == "GC-FUNCTION" then
            add("-- gc function (loadstring'd, no instance)")
        else
            add("-- no data")
        end
        add("")
    end

    add("==========================================")
    add("  END OF EXPORT — PHANTOM v19.0")
    add("==========================================")

    -- chunked concat
    local chunks = {}
    local chunkSize = 500
    for i = 1, #buf, chunkSize do
        local part = {}
        for j = i, math.min(i + chunkSize - 1, #buf) do
            part[#part + 1] = buf[j]
        end
        chunks[#chunks + 1] = table.concat(part, "\n")
        if i % (chunkSize * 4) == 0 then task.wait() end
    end
    return table.concat(chunks, "\n")
end

-- ============== v19 NEW: JSON EXPORT ==============

local function buildJson(fp, genre)
    local out = {
        game = {name = GameName, placeId = PlaceId},
        date = os.date("%Y-%m-%d %H:%M:%S"),
        executor = executorInfo,
        tier = fp,
        genre = genre,
        stats = State.stats,
        scriptTypes = State.scriptTypes,
        remotes = {
            events = State.remotes.events,
            functions = State.remotes.functions,
            bindables = State.remotes.bindables,
            bindableFuncs = State.remotes.bindableFuncs,
        },
        remoteArgPatterns = State.remoteArgPatterns,
        objects = State.objects,
        assets = State.assets,
        obfuscators = State.obfuscators,
        security = {
            acDetections = State.acDetections,
            bdDetections = State.bdDetections,
            webhookHits = State.webhookHits,
            requireMap = State.requireMap,
        },
        scripts = {},
    }
    for _, r in ipairs(State.results) do
        table.insert(out.scripts, {
            path = r.path,
            name = r.name,
            className = r.className,
            scriptType = r.scriptType,
            status = r.status,
            size = r.size,
            obfuscator = r.obfuscator,
            source = r.status == "SOURCE" and r.source:sub(1, CFG.maxSourceChars) or nil,
            bytecode = r.status == "BYTECODE" and r.bytecode:sub(1, CFG.maxBytecodeDump) or nil,
            envDump = r.envDump,
        })
        task.wait()
    end
    local ok, encoded = pcall(function() return HttpService:JSONEncode(out) end)
    if ok then return encoded end
    return nil
end

-- ============== v19 SPY: __namecall + __index + __newindex + require ==============

local Spy = {
    enabled = false,
    log = {},
    propLog = {},
    maxLog = 200,
    maxPropLog = 200,
    hookInstalled = false,
    originalNamecall = nil,
    originalIndex = nil,
    originalNewindex = nil,
    requireHooked = false,
    originalRequire = nil,
}

local function spyFormat(entry)
    local argStr = ""
    if entry.args and #entry.args > 0 then
        local parts = {}
        for i, a in ipairs(entry.args) do
            if i > 5 then break end
            local s = "?"
            pcall(function()
                if type(a) == "string" then
                    s = '"' .. a:sub(1, 30) .. (#a > 30 and "..." or "") .. '"'
                elseif type(a) == "table" then
                    s = "{table:" .. tostring(a) .. "}"
                else
                    s = tostring(a):sub(1, 30)
                end
            end)
            table.insert(parts, s)
        end
        argStr = table.concat(parts, ", ")
    end
    return string.format("[%s] %s.%s(%s)", entry.time, entry.remote, entry.method, argStr)
end

local function spyPush(entry)
    table.insert(Spy.log, entry)
    if #Spy.log > Spy.maxLog then table.remove(Spy.log, 1) end
end

local function propPush(entry)
    table.insert(Spy.propLog, entry)
    if #Spy.propLog > Spy.maxPropLog then table.remove(Spy.propLog, 1) end
end

local function installSpyHook()
    if Spy.hookInstalled then return true end
    if not hookmetamethod or not getrawmetatable or not setreadonly or not getnamecallmethod then
        warn("[Phantom Spy] executor missing metamethod hooks")
        return false
    end

    local mt = getrawmetatable(game)
    local origNamecall = mt.__namecall
    local origIndex = mt.__index
    local origNewindex = mt.__newindex
    setreadonly(mt, false)
    mt.__namecall = function(self, ...)
        local method = getnamecallmethod()
        if Spy.enabled and (method == "FireServer" or method == "InvokeServer") then
            local isRemote = false
            pcall(function()
                isRemote = self:IsA("RemoteEvent") or self:IsA("RemoteFunction")
            end)
            if isRemote then
                local path = "?"
                pcall(function() path = self:GetFullName() end)
                spyPush({
                    time = os.date("%H:%M:%S"),
                    remote = path,
                    method = method,
                    args = {...},
                })
            end
        end
        return origNamecall(self, ...)
    end
    if origIndex then
        mt.__index = function(self, key)
            local r = origIndex(self, key)
            if Spy.enabled and typeof(self) == "Instance" then
                -- only log for ValueBase property reads on values
                pcall(function()
                    if self:IsA("ValueBase") and key == "Value" then
                        propPush({time = os.date("%H:%M:%S"), kind = "READ", path = self:GetFullName(), key = key, value = tostring(r):sub(1, 60)})
                    end
                end)
            end
            return r
        end
    end
    if origNewindex then
        mt.__newindex = function(self, key, val)
            if Spy.enabled and typeof(self) == "Instance" then
                pcall(function()
                    if self:IsA("ValueBase") and key == "Value" then
                        propPush({time = os.date("%H:%M:%S"), kind = "WRITE", path = self:GetFullName(), key = key, value = tostring(val):sub(1, 60)})
                    elseif self:IsA("Humanoid") and (key == "WalkSpeed" or key == "JumpPower" or key == "HipHeight") then
                        propPush({time = os.date("%H:%M:%S"), kind = "WRITE", path = self:GetFullName(), key = key, value = tostring(val):sub(1, 60)})
                    end
                end)
            end
            return origNewindex(self, key, val)
        end
    end
    setreadonly(mt, true)

    Spy.originalNamecall = origNamecall
    Spy.originalIndex = origIndex
    Spy.originalNewindex = origNewindex
    Spy.hookInstalled = true
    return true
end

local function installRequireHook()
    if Spy.requireHooked then return end
    if not hookfunction then return end
    local ok, err = pcall(function()
        local rfn = getgenv().require or require
        if not rfn then return end
        Spy.originalRequire = rfn
        local hooked = hookfunction(rfn, function(mod)
            if Spy.enabled then
                local path = "?"
                pcall(function() path = typeof(mod) == "Instance" and mod:GetFullName() or tostring(mod) end)
                spyPush({time = os.date("%H:%M:%S"), remote = path, method = "require", args = {}})
            end
            return Spy.originalRequire(mod)
        end)
        getgenv().require = hooked
        Spy.requireHooked = true
    end)
    if not ok then warn("[Phantom Spy] require hook failed: " .. tostring(err)) end
end

local function uninstallSpyHook()
    if not Spy.hookInstalled then return end
    if getrawmetatable and setreadonly then
        local mt = getrawmetatable(game)
        setreadonly(mt, false)
        if Spy.originalNamecall then mt.__namecall = Spy.originalNamecall end
        if Spy.originalIndex then mt.__index = Spy.originalIndex end
        if Spy.originalNewindex then mt.__newindex = Spy.originalNewindex end
        setreadonly(mt, true)
    end
    Spy.hookInstalled = false
    Spy.originalNamecall = nil
    Spy.originalIndex = nil
    Spy.originalNewindex = nil
end

local function spyEnable()
    if not installSpyHook() then return false end
    installRequireHook()
    Spy.enabled = true
    Spy.log = {}
    Spy.propLog = {}
    return true
end

local function spyDisable()
    Spy.enabled = false
end

local function spyGetText()
    if #Spy.log == 0 then return "no remote calls captured yet" end
    local lines = {}
    for _, e in ipairs(Spy.log) do table.insert(lines, spyFormat(e)) end
    return table.concat(lines, "\n")
end

local function propGetText()
    if #Spy.propLog == 0 then return "no property writes captured yet" end
    local lines = {}
    for _, e in ipairs(Spy.propLog) do
        table.insert(lines, string.format("[%s] %s %s.%s = %s", e.time, e.kind, e.path, e.key, e.value))
    end
    return table.concat(lines, "\n")
end

-- ============== SCRIPT HELPERS ==============

local function getScriptPathList()
    local list = {}
    for _, r in ipairs(State.results) do
        local display = string.format("[%s][%s] %s", r.status, r.scriptType or "?", r.path)
        if #display > 90 then display = display:sub(1, 87) .. "..." end
        table.insert(list, display)
    end
    return list
end

local function findScriptByDisplay(display)
    for _, r in ipairs(State.results) do
        local d = string.format("[%s][%s] %s", r.status, r.scriptType or "?", r.path)
        if #d > 90 then d = d:sub(1, 87) .. "..." end
        if d == display then return r end
    end
    return nil
end

local function getRemotePathList()
    local list = {}
    for _, e in ipairs(State.remotes.events) do table.insert(list, "[E] " .. e.path) end
    for _, f in ipairs(State.remotes.functions) do table.insert(list, "[F] " .. f.path) end
    return list
end

local function getObjectList(kind)
    if kind == "npcs" then
        local l = {}
        for _, n in ipairs(State.objects.humanoids) do
            table.insert(l, string.format("%s | HP:%s/%s | %s", n.name, tostring(n.hp), tostring(n.mhp), n.path))
        end
        return l
    elseif kind == "players" then
        local l = {}
        for _, p in ipairs(State.objects.players) do
            table.insert(l, string.format("%s (%s) | HP:%s/%s", p.name, p.displayName, tostring(p.hp), tostring(p.mhp)))
        end
        return l
    elseif kind == "values" then
        local l = {}
        for _, v in ipairs(State.objects.values) do
            table.insert(l, string.format("[%s] %s = %s", v.class, v.path, tostring(v.val or "?")))
        end
        return l
    elseif kind == "tools" then
        local l = {}
        for _, t in ipairs(State.objects.tools) do
            table.insert(l, t.path .. (t.tip ~= "" and (" | " .. t.tip) or ""))
        end
        return l
    elseif kind == "prompts" then
        local l = {}
        for _, p in ipairs(State.objects.prompts) do table.insert(l, p.path) end
        return l
    elseif kind == "clicks" then
        local l = {}
        for _, c in ipairs(State.objects.clickDetectors) do table.insert(l, c.path) end
        return l
    elseif kind == "spawns" then
        local l = {}
        for _, s in ipairs(State.objects.spawns) do table.insert(l, s.path .. " @ " .. s.pos) end
        return l
    end
    return {}
end

local function copyText(text)
    if not setclipboard then
        UI:Notify({ Title = "Clipboard", Content = "setclipboard not available", Time = 3 })
        return false
    end
    setclipboard(text)
    UI:Notify({ Title = "Copied", Content = #text .. " chars", Time = 2 })
    return true
end

-- ============== STAGE RUNNERS ==============

local function runStage(name, fn, doneMsg)
    if State.scanning then
        UI:Notify({ Title = "Busy", Content = "Another scan is running", Time = 2 })
        return
    end
    State.scanning = true
    UI:Notify({ Title = "Scan", Content = name .. " started...", Time = 2 })
    task.spawn(function()
        local ok, err = pcall(fn)
        State.scanning = false
        if ok then
            UI:Notify({ Title = "Done", Content = doneMsg, Time = 3 })
        else
            UI:Notify({ Title = "Error", Content = tostring(err):sub(1, 100), Time = 5 })
            warn("[Phantom] " .. name .. " error: " .. tostring(err) .. "\n" .. debug.traceback())
        end
    end)
end

local function stageWalkOnly()
    unifiedWalk()
    if CFG.useExecDiscovery then discoverExecutorScripts() end
    if CFG.useGcWalk then gcWalk() end
    State.lastScan = os.time()
    print("[Phantom v19] walk: " .. State.stats.total .. " scripts, gc:" .. State.stats.gcDiscovered .. ", exec:" .. State.stats.execDiscovered)
end

local function stageGrabSources()
    if #State.results == 0 then
        UI:Notify({ Title = "Walk first", Content = "No scripts in memory", Time = 3 })
        return
    end
    grabSources()
    print("[Phantom v19] sources: " .. State.stats.source .. " src, " .. State.stats.bytecode .. " bc, " .. State.stats.garbageFiltered .. " garbage, " .. State.stats.obfuscated .. " obf")
end

local function stageEnvDump()
    if #State.results == 0 then
        UI:Notify({ Title = "Walk first", Content = "No scripts", Time = 3 })
        return
    end
    envWalk()
end

local function stageDecompileFailed()
    if #State.results == 0 then
        UI:Notify({ Title = "Walk first", Content = "No scripts", Time = 3 })
        return
    end
    decompileAllRemaining()
    print("[Phantom v19] decompile retry done")
end

local function stageSecurity()
    if #State.results == 0 then
        UI:Notify({ Title = "Walk first", Content = "No scripts", Time = 3 })
        return
    end
    scanSecurity()
    print("[Phantom v19] security: " .. #State.acDetections .. " AC, " .. #State.bdDetections .. " bd, " .. #State.webhookHits .. " wh")
end

local function stageRemoteInfer()
    if #State.results == 0 then
        UI:Notify({ Title = "Walk first", Content = "No scripts", Time = 3 })
        return
    end
    inferRemoteArgs()
end

local function stageAnalyze()
    local genre = detectGenre()
    local fp = analyzeFingerprint()
    State.lastGenre = genre
    State.lastFingerprint = fp
    print("[Phantom v19] analysis: " .. fp.tier .. " / " .. genre.name)
end

local function stageExport()
    if #State.results == 0 then
        UI:Notify({ Title = "Nothing", Content = "Walk first", Time = 3 })
        return
    end
    if not State.lastFingerprint then stageAnalyze() end
    local export = buildExport(State.lastFingerprint, State.lastGenre)
    State.lastExport = export
    local path = attemptSave(export, EXPORT_FILENAME)
    if path then
        SAVED_PATH = path
        UI:Notify({ Title = "Saved .txt", Content = path, Time = 4 })
    else
        UI:Notify({ Title = "Save failed", Content = "Check F9", Time = 4 })
    end
    if CFG.saveJson and HttpService then
        local json = buildJson(State.lastFingerprint, State.lastGenre)
        if json then
            State.lastJson = json
            local jpath = attemptSave(json, JSON_FILENAME)
            if jpath then
                SAVED_JSON = jpath
                UI:Notify({ Title = "Saved .json", Content = jpath, Time = 4 })
            end
        end
    end
end

local function stageFullScan()
    UI:Notify({ Title = "Full Scan", Content = "1/8: Walk...", Time = 2 })
    unifiedWalk()
    if CFG.useExecDiscovery then discoverExecutorScripts() end
    if CFG.useGcWalk then gcWalk() end
    UI:Notify({ Title = "Full Scan", Content = "2/8: Sources...", Time = 2 })
    grabSources()
    UI:Notify({ Title = "Full Scan", Content = "3/8: Decompile...", Time = 2 })
    decompileAllRemaining()
    UI:Notify({ Title = "Full Scan", Content = "4/8: Env dump...", Time = 2 })
    envWalk()
    UI:Notify({ Title = "Full Scan", Content = "5/8: Security...", Time = 2 })
    scanSecurity()
    UI:Notify({ Title = "Full Scan", Content = "6/8: Remote inference...", Time = 2 })
    inferRemoteArgs()
    UI:Notify({ Title = "Full Scan", Content = "7/8: Analysis...", Time = 2 })
    stageAnalyze()
    UI:Notify({ Title = "Full Scan", Content = "8/8: Export...", Time = 2 })
    stageExport()
    State.lastScan = os.time()
end

-- ============== UI BUILD ==============

local Window = UI:MakeWindow({
    Title = "Phantom Scanner v19",
    Author = "SMITH",
    Size = UDim2.fromOffset(570, 480),
})

-- ===== Overview =====
local OverviewTab = Window:MakeTab({
    Title = "Overview",
    Icon = "rbxassetid://4370306966",
    Description = "Run scan stages and view game info",
})

OverviewTab:AddParagraph({
    Title = "Game: " .. GameName,
    Description = "Place ID: " .. tostring(PlaceId) .. " | Executor: " .. executorInfo .. " | UI: " .. usingLib,
})

OverviewTab:AddSection({ Title = "Scan Stages", Description = "v19 adds getgc walk, getsenv dump, obfuscator detection, parallel decompile, remote arg inference" })

OverviewTab:AddButton({
    Title = "Run Full Scan (v19)",
    Description = "Walk + getgc + exec-discovery → sources (with garbage filter) → decompile (parallel) → env dump → security → remote inference → analysis → export .txt + .json",
    Callback = function() runStage("Full scan", stageFullScan, "Full scan complete") end,
})

OverviewTab:AddButton({
    Title = "Deep Walk (containers + exec + getgc)",
    Description = "Walks all client containers, executor discovery, AND getgc() to catch loadstring'd code. No source grab — fast inventory.",
    Callback = function() runStage("Deep walk", stageWalkOnly, "Walk complete") end,
})

OverviewTab:AddButton({
    Title = "Grab Sources",
    Description = "getsrc + getscriptbytecode with garbage filter + obfuscator detection.",
    Callback = function() runStage("Sources", stageGrabSources, "Sources grabbed") end,
})

OverviewTab:AddButton({
    Title = "Decompile Failed",
    Description = "Parallel retry of decompile on NODECOMP scripts.",
    Callback = function() runStage("Decompile", stageDecompileFailed, "Decompile retry done") end,
})

OverviewTab:AddButton({
    Title = "Dump Script Environments",
    Description = "getsenv(module) for each ModuleScript/LocalScript — dumps globals the script set (module exports).",
    Callback = function() runStage("Env dump", stageEnvDump, "Env dump complete") end,
})

OverviewTab:AddButton({
    Title = "Security Scan",
    Description = "AC / backdoor / webhook / require pattern matching.",
    Callback = function() runStage("Security", stageSecurity, "Security scan complete") end,
})

OverviewTab:AddButton({
    Title = "Infer Remote Args",
    Description = "Scans source for :FireServer(...) / :InvokeServer(...) calls — extracts arg expressions.",
    Callback = function() runStage("Remote infer", stageRemoteInfer, "Remote args inferred") end,
})

OverviewTab:AddButton({
    Title = "Tier + Genre Detect",
    Description = "Classifies TIER 1/2/3 + genre based on remote naming, source visibility, AC, obfuscators, dynamic scripts.",
    Callback = function() runStage("Analyze", stageAnalyze, "Analysis complete") end,
})

OverviewTab:AddSection({ Title = "Export" })

OverviewTab:AddButton({
    Title = "Export to File (.txt + .json)",
    Description = "Writes both text and JSON exports.",
    Callback = function()
        if not State.lastExport then
            if #State.results == 0 then
                UI:Notify({ Title = "Nothing", Content = "Run a scan first", Time = 3 })
                return
            end
            stageAnalyze()
        end
        stageExport()
    end,
})

OverviewTab:AddButton({
    Title = "Copy Export (TXT) to Clipboard",
    Description = "Copies text export to clipboard.",
    Callback = function()
        if not State.lastExport then
            if #State.results == 0 then
                UI:Notify({ Title = "Nothing", Content = "Scan first", Time = 3 })
                return
            end
            stageAnalyze()
            State.lastExport = buildExport(State.lastFingerprint, State.lastGenre)
        end
        copyText(State.lastExport)
    end,
})

OverviewTab:AddButton({
    Title = "Copy Export (JSON) to Clipboard",
    Description = "Copies JSON export to clipboard.",
    Callback = function()
        if not State.lastJson then
            if #State.results == 0 then
                UI:Notify({ Title = "Nothing", Content = "Scan first", Time = 3 })
                return
            end
            if not State.lastFingerprint then stageAnalyze() end
            State.lastJson = buildJson(State.lastFingerprint, State.lastGenre)
        end
        if State.lastJson then copyText(State.lastJson) end
    end,
})

OverviewTab:AddButton({
    Title = "Copy Save Path",
    Description = "Copies the last save path.",
    Callback = function()
        if SAVED_PATH then copyText(SAVED_PATH)
        else UI:Notify({ Title = "No save", Content = "Nothing saved yet", Time = 2 }) end
    end,
})

-- ===== Stats =====
local StatsTab = Window:MakeTab({
    Title = "Stats",
    Icon = "rbxassetid://4370306966",
    Description = "Live scan counts, script type breakdown, tier/genre",
})

StatsTab:AddParagraph({
    Title = "Live counts",
    Description = "Updates every 2s.",
})

local statsParagraph
statsParagraph = StatsTab:AddParagraph({ Title = "No scan yet", Description = "" })

local function buildStatsLine()
    return string.format(
        "scripts: %d | remotes: %d | npcs: %d\nplayers: %d | values: %d | items: %d\nScript:%d Local:%d Module:%d Core:%d Dynamic:%d GC:%d\ngc-found:%d | env:%d | obf:%d | garbage:%d",
        State.stats.total,
        #State.remotes.events + #State.remotes.functions,
        #State.objects.humanoids,
        #State.objects.players,
        #State.objects.values,
        #State.objects.tools,
        State.scriptTypes.Script,
        State.scriptTypes.LocalScript,
        State.scriptTypes.ModuleScript,
        State.scriptTypes.CoreScript,
        State.scriptTypes.Dynamic,
        State.scriptTypes.GCFunction,
        State.stats.gcDiscovered,
        State.stats.envDumped,
        State.stats.obfuscated,
        State.stats.garbageFiltered
    )
end

StatsTab:AddButton({
    Title = "Refresh Stats",
    Description = "Updates paragraph above.",
    Callback = function()
        if statsParagraph and statsParagraph.Set then
            statsParagraph:Set({ Title = "Stats", Description = buildStatsLine() })
        end
    end,
})

task.spawn(function()
    while true do
        task.wait(2)
        if statsParagraph and statsParagraph.Set then
            pcall(function() statsParagraph:Set({ Title = "Stats", Description = buildStatsLine() }) end)
        end
    end
end)

-- ===== Scripts =====
local ScriptsTab = Window:MakeTab({
    Title = "Scripts",
    Icon = "rbxassetid://4370306966",
    Description = "Browse all scripts including CoreScript/Dynamic/GCFunction",
})

local selectedScript = nil
local scriptDropdown = ScriptsTab:AddDropdown({
    Title = "Script",
    Values = {"(none)"},
    Default = "(none)",
    Callback = function(v) selectedScript = v end,
})

ScriptsTab:AddButton({
    Title = "Refresh List",
    Description = "Rebuilds dropdown from State.",
    Callback = function()
        local list = getScriptPathList()
        if #list == 0 then
            UI:Notify({ Title = "Empty", Content = "Walk first", Time = 2 })
            return
        end
        if scriptDropdown and scriptDropdown.Refresh then
            scriptDropdown:Refresh(list, "Refresh")
        end
        UI:Notify({ Title = "Loaded", Content = #list .. " scripts", Time = 2 })
    end,
})

ScriptsTab:AddButton({
    Title = "Copy Source",
    Description = "Copies selected script source.",
    Callback = function()
        if not selectedScript then return end
        local entry = findScriptByDisplay(selectedScript)
        if not entry then return end
        local text = ""
        if entry.status == "SOURCE" then text = entry.source
        elseif entry.status == "BYTECODE" then text = entry.bytecode
        else
            UI:Notify({ Title = "No data", Content = "Status: " .. entry.status, Time = 2 })
            return
        end
        copyText(text)
    end,
})

ScriptsTab:AddButton({
    Title = "Force Decompile Selected",
    Description = "Re-decompile ignoring cache.",
    Callback = function()
        if not selectedScript then return end
        local entry = findScriptByDisplay(selectedScript)
        if not entry then return end
        task.spawn(function()
            local ok = decompileOne(entry)
            if ok then UI:Notify({ Title = "Decompiled", Content = "Source available", Time = 2 })
            else UI:Notify({ Title = "Failed", Content = "Empty result", Time = 3 }) end
        end)
    end,
})

-- ===== Remotes =====
local RemotesTab = Window:MakeTab({
    Title = "Remotes",
    Icon = "rbxassetid://4370306966",
    Description = "Remotes + live spy (namecall + property + require)",
})

local selectedRemote = nil
local remoteDropdown = RemotesTab:AddDropdown({
    Title = "Remote",
    Values = {"(none)"},
    Default = "(none)",
    Callback = function(v) selectedRemote = v end,
})

RemotesTab:AddButton({
    Title = "Refresh List",
    Callback = function()
        local list = getRemotePathList()
        if #list == 0 then return end
        if remoteDropdown and remoteDropdown.Refresh then remoteDropdown:Refresh(list, "Refresh") end
        UI:Notify({ Title = "Loaded", Content = #list .. " remotes", Time = 2 })
    end,
})

RemotesTab:AddButton({
    Title = "Copy Selected Remote Path",
    Callback = function()
        if not selectedRemote then return end
        copyText((selectedRemote:gsub("^%[[EF]%] ", "")))
    end,
})

RemotesTab:AddButton({
    Title = "Copy All Remotes",
    Callback = function()
        copyText(table.concat(getRemotePathList(), "\n"))
    end,
})

RemotesTab:AddSection({ Title = "Live Spy (v19)", Description = "Captures FireServer/InvokeServer, Value writes, Humanoid writes, and require() calls" })

RemotesTab:AddToggle({
    Title = "Enable Live Spy",
    Description = "Hooks __namecall + __index + __newindex + require.",
    Default = false,
    Callback = function(v)
        if v then
            if spyEnable() then
                UI:Notify({ Title = "Spy ON", Content = "All hooks installed", Time = 2 })
            else
                UI:Notify({ Title = "Failed", Content = "Missing executor funcs", Time = 4 })
            end
        else
            spyDisable()
            UI:Notify({ Title = "Spy OFF", Content = "Hooks idle", Time = 2 })
        end
    end,
})

RemotesTab:AddButton({
    Title = "Copy Spy Log (remote calls)",
    Callback = function()
        if #Spy.log == 0 then UI:Notify({ Title = "Empty", Content = "No calls yet", Time = 2 }) return end
        copyText(spyGetText())
    end,
})

RemotesTab:AddButton({
    Title = "Copy Prop Log (property writes)",
    Callback = function()
        if #Spy.propLog == 0 then UI:Notify({ Title = "Empty", Content = "No writes yet", Time = 2 }) return end
        copyText(propGetText())
    end,
})

RemotesTab:AddButton({
    Title = "Clear Both Logs",
    Callback = function()
        Spy.log = {}
        Spy.propLog = {}
        UI:Notify({ Title = "Cleared", Content = "Logs reset", Time = 1 })
    end,
})

RemotesTab:AddButton({
    Title = "Print Logs to Console",
    Callback = function()
        print("[Phantom Spy] === " .. #Spy.log .. " calls ===")
        for _, e in ipairs(Spy.log) do print("[Phantom Spy] " .. spyFormat(e)) end
        print("[Phantom Spy] === " .. #Spy.propLog .. " writes ===")
        for _, e in ipairs(Spy.propLog) do
            print(string.format("[Phantom Spy] %s %s.%s = %s", e.kind, e.path, e.key, e.value))
        end
        UI:Notify({ Title = "Printed", Content = "See F9", Time = 2 })
    end,
})

-- ===== Objects =====
local ObjectsTab = Window:MakeTab({
    Title = "Objects",
    Icon = "rbxassetid://4370306966",
    Description = "Browse NPCs, players, values, tools, prompts, clicks, spawns",
})

local selectedObjectKind = "npcs"
local selectedObject = nil

ObjectsTab:AddDropdown({
    Title = "Kind",
    Values = {"npcs", "players", "values", "tools", "prompts", "clicks", "spawns"},
    Default = "npcs",
    Callback = function(v) selectedObjectKind = v end,
})

local objectListDropdown = ObjectsTab:AddDropdown({
    Title = "Items",
    Values = {"(refresh first)"},
    Default = "(refresh first)",
    Callback = function(v) selectedObject = v end,
})

ObjectsTab:AddButton({
    Title = "Refresh Items",
    Callback = function()
        local list = getObjectList(selectedObjectKind)
        if #list == 0 then UI:Notify({ Title = "Empty", Content = "No " .. selectedObjectKind, Time = 2 }) return end
        if objectListDropdown and objectListDropdown.Refresh then objectListDropdown:Refresh(list, "Refresh") end
        UI:Notify({ Title = "Loaded", Content = #list .. " items", Time = 2 })
    end,
})

ObjectsTab:AddButton({
    Title = "Copy Selected",
    Callback = function()
        if not selectedObject or selectedObject == "(refresh first)" then return end
        copyText(selectedObject)
    end,
})

ObjectsTab:AddButton({
    Title = "Copy All (Current Kind)",
    Callback = function()
        local list = getObjectList(selectedObjectKind)
        if #list > 0 then copyText(table.concat(list, "\n")) end
    end,
})

-- ===== Security =====
local SecurityTab = Window:MakeTab({
    Title = "Security",
    Icon = "rbxassetid://4370306966",
    Description = "AC / backdoor / webhook / obfuscator reports",
})

local secParagraph
secParagraph = SecurityTab:AddParagraph({ Title = "No scan", Description = "Run Security Scan first" })

local function refreshSecurity()
    local text = string.format(
        "Anti-Cheat hits: %d\nBackdoor hits: %d\nWebhook hits: %d\nRequire() calls: %d\nObfuscators: %d",
        #State.acDetections, #State.bdDetections, #State.webhookHits, #State.requireMap, #State.obfuscators
    )
    if #State.acDetections > 20 then text = text .. "\n\n! STRONG AC" end
    if #State.bdDetections > 0 then text = text .. "\n\n! BACKDOOR" end
    if #State.webhookHits > 0 then text = text .. "\n\n! WEBHOOK" end
    if #State.obfuscators > 0 then text = text .. "\n\n! OBFUSCATED" end
    return text
end

SecurityTab:AddButton({
    Title = "Refresh Summary",
    Callback = function()
        if secParagraph and secParagraph.Set then
            secParagraph:Set({ Title = "Security", Description = refreshSecurity() })
        end
    end,
})

local function reportLines(source, cap)
    local lines = {}
    for i, d in ipairs(source) do
        if i > cap then table.insert(lines, "...more"); break end
        if d.pattern then
            table.insert(lines, string.format("%s [L%d] (%s): %s", d.script, d.line, d.pattern, d.text))
        else
            table.insert(lines, string.format("%s -> %s", d.script, d.type))
        end
    end
    return lines
end

SecurityTab:AddButton({
    Title = "Copy AC Report",
    Callback = function()
        if #State.acDetections == 0 then return end
        copyText(table.concat(reportLines(State.acDetections, 100), "\n"))
    end,
})

SecurityTab:AddButton({
    Title = "Copy Backdoor Report",
    Callback = function()
        if #State.bdDetections == 0 then return end
        copyText(table.concat(reportLines(State.bdDetections, 100), "\n"))
    end,
})

SecurityTab:AddButton({
    Title = "Copy Webhook Report",
    Callback = function()
        if #State.webhookHits == 0 then return end
        copyText(table.concat(reportLines(State.webhookHits, 50), "\n"))
    end,
})

SecurityTab:AddButton({
    Title = "Copy Obfuscator Report",
    Callback = function()
        if #State.obfuscators == 0 then return end
        copyText(table.concat(reportLines(State.obfuscators, 50), "\n"))
    end,
})

-- ===== Settings =====
local SettingsTab = Window:MakeTab({
    Title = "Settings",
    Icon = "rbxassetid://4370306966",
    Description = "Tune performance, coverage, output",
})

SettingsTab:AddParagraph({ Title = "Performance", Description = "Frame budget + yield chunk control smoothness." })

SettingsTab:AddSlider({
    Title = "Frame Budget (ms)",
    Min = 1, Max = 30, Default = 8,
    Callback = function(v) CFG.frameBudgetMS = v end,
})

SettingsTab:AddSlider({
    Title = "Max Instances",
    Min = 10000, Max = 10000000, Default = 5000000,
    Callback = function(v) CFG.maxInstances = v end,
})

SettingsTab:AddSlider({
    Title = "Decompile Retries",
    Min = 1, Max = 5, Default = 2,
    Callback = function(v) CFG.decompRetries = v end,
})

SettingsTab:AddSection({ Title = "v19 Coverage" })

SettingsTab:AddToggle({
    Title = "getgc() Walk",
    Description = "Catches loadstring'd code not in instance tree. ON by default.",
    Default = true,
    Callback = function(v) CFG.useGcWalk = v end,
})

SettingsTab:AddSlider({
    Title = "GC Function Cap",
    Description = "Cap on unique gc-sourced functions. 5000 default.",
    Min = 100, Max = 20000, Default = 5000,
    Callback = function(v) CFG.gcFunctionCap = v end,
})

SettingsTab:AddToggle({
    Title = "getsenv() Dump",
    Description = "Dumps env for ModuleScripts/LocalScripts.",
    Default = true,
    Callback = function(v) CFG.useEnvDump = v end,
})

SettingsTab:AddToggle({
    Title = "Scan CoreGui/CorePackages",
    Default = true,
    Callback = function(v) CFG.scanCoreGui = v end,
})

SettingsTab:AddToggle({
    Title = "Scan Backpack",
    Default = true,
    Callback = function(v) CFG.scanBackpack = v end,
})

SettingsTab:AddToggle({
    Title = "Executor Discovery",
    Default = true,
    Callback = function(v) CFG.useExecDiscovery = v end,
})

SettingsTab:AddToggle({
    Title = "Infer Remote Args",
    Default = true,
    Callback = function(v) CFG.inferRemoteArgs = v end,
})

SettingsTab:AddToggle({
    Title = "Filter Garbage Sources",
    Default = true,
    Callback = function(v) CFG.filterGarbage = v end,
})

SettingsTab:AddToggle({
    Title = "Parallel Decompile",
    Default = true,
    Callback = function(v) CFG.parallelDecompile = v end,
})

SettingsTab:AddSlider({
    Title = "Parallel Cap",
    Min = 1, Max = 16, Default = 4,
    Callback = function(v) CFG.parallelCap = v end,
})

SettingsTab:AddToggle({
    Title = "Save JSON Export",
    Default = true,
    Callback = function(v) CFG.saveJson = v end,
})

SettingsTab:AddSection({ Title = "Anti-Freeze" })

SettingsTab:AddToggle({
    Title = "Skip Workspace Entirely",
    Default = false,
    Callback = function(v) CFG.skipWorkspace = v end,
})

SettingsTab:AddSlider({
    Title = "Workspace Depth Limit",
    Min = 0, Max = 20, Default = 5,
    Callback = function(v) CFG.wsDepthLimit = v end,
})

SettingsTab:AddSlider({
    Title = "Yield Chunk",
    Min = 1, Max = 100, Default = 10,
    Callback = function(v) CFG.yieldChunk = v end,
})

SettingsTab:AddSlider({
    Title = "Max Scripts to Grab",
    Min = 0, Max = 5000, Default = 0,
    Callback = function(v) CFG.maxScripts = v end,
})

SettingsTab:AddSection({ Title = "Output Limits" })

SettingsTab:AddSlider({
    Title = "Max Source Chars",
    Min = 10000, Max = 2000000, Default = 500000,
    Callback = function(v) CFG.maxSourceChars = v end,
})

SettingsTab:AddSlider({
    Title = "Max Bytecode Dump",
    Min = 1000, Max = 200000, Default = 50000,
    Callback = function(v) CFG.maxBytecodeDump = v end,
})

SettingsTab:AddToggle({
    Title = "Save Bytecode",
    Default = true,
    Callback = function(v) CFG.saveBytecode = v end,
})

SettingsTab:AddSection({ Title = "Unload" })

SettingsTab:AddButton({
    Title = "Unload Scanner (Killswitch)",
    Description = "Destroys UI, restores all hooks, clears state.",
    Callback = function()
        spyDisable()
        uninstallSpyHook()
        State.results = {}
        State.hashes = {}
        State.remotes = {events = {}, functions = {}, bindables = {}, bindableFuncs = {}}
        State.objects = {prompts = {}, clickDetectors = {}, humanoids = {}, spawns = {}, values = {}, players = {}, tools = {}}
        State.assets = {sounds = {}, animations = {}}
        State.acDetections = {}
        State.bdDetections = {}
        State.webhookHits = {}
        State.requireMap = {}
        State.obfuscators = {}
        State.remoteArgPatterns = {}
        State.envDumps = {}
        State.gcFunctions = {}
        Spy.log = {}
        Spy.propLog = {}
        UI:Destroy()
        print("[Phantom v19] unloaded")
    end,
})

-- ============== INIT ==============

UI:Init()

print("[Phantom v19.0] loaded")
print("[Phantom v19.0] Game: " .. GameName .. " | PlaceId: " .. tostring(PlaceId))
print("[Phantom v19.0] Executor: " .. executorInfo .. " | UI: " .. usingLib)
print("[Phantom v19.0] TXT: " .. EXPORT_FILENAME .. " | JSON: " .. JSON_FILENAME)
print("[Phantom v19.0] NEW: getgc, getsenv, obfuscator detect, garbage filter, parallel decompile, remote arg inference, prop spy, require hook, JSON export")
print("BUILD OK")
