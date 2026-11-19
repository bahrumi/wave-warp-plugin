-- Wave Warp for Aseprite
-- Animated wave distortions + shading, inspired by After Effects' Wave Warp.
-- Menu: Edit > FX > Wave Warp...

local Core -- loaded in init()
local pluginRef

------------------------------------------------------------------------------
-- Built-in presets
------------------------------------------------------------------------------

local BUILTIN_PRESETS = {
  { name = "Flag (pinned left)", params = {
      waveType = "Sine", height = 2, width = 20, direction = 90, speed = 1,
      pinning = "Left Edge", shading = true, shadingMode = "Detailed",
      lightAngle = 0, highlight = 35, shadow = 35, bands = 1 } },
  { name = "Rope (pinned both ends)", params = {
      waveType = "Sine", height = 3, width = 48, direction = 90, speed = 1,
      pinning = "Vertical Edges" } },
  { name = "Hair / Cape (pinned top)", params = {
      waveType = "Sine", height = 2, width = 18, direction = 180, speed = 1,
      pinning = "Top Edge" } },
  { name = "Fire (pinned bottom)", params = {
      waveType = "Sine", height = 2, width = 8, direction = 0, speed = 2,
      pinning = "Bottom Edge", frames = 8, duration = 80 } },
  { name = "Ghost tail", params = {
      waveType = "Triangle", height = 2, width = 12, direction = 180, speed = 1,
      pinning = "Top Edge", pinFalloff = 60, frames = 8 } },
  { name = "Water reflection", params = {
      waveType = "Sine", height = 1, width = 6, direction = 180, speed = 1,
      pinning = "None", edgeMode = "Clamp", frames = 8 } },
  { name = "Heat haze", params = {
      waveType = "Smooth Noise", height = 1, width = 5, direction = 0, speed = 2,
      pinning = "None", edgeMode = "Clamp", frames = 16, duration = 60 } },
  { name = "Jelly wobble", params = {
      waveType = "Sine", height = 2, width = 32, direction = 45, speed = 1,
      pinning = "Bottom Edge", frames = 10 } },
  { name = "Glitch", params = {
      waveType = "Square", height = 2, width = 6, direction = 180, speed = 3,
      pinning = "None", frames = 6, duration = 60 } },
}

------------------------------------------------------------------------------
-- Preferences
------------------------------------------------------------------------------

local function prefs()
  if not pluginRef then return {} end
  local p = pluginRef.preferences
  if type(p.userPresets) ~= "table" then p.userPresets = {} end
  return p
end

local function presetNames()
  local names = { "(choose a preset)" }
  for _, ps in ipairs(BUILTIN_PRESETS) do names[#names + 1] = ps.name end
  local user = prefs().userPresets or {}
  local keys = {}
  for k in pairs(user) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do names[#names + 1] = "* " .. k end
  return names
end

local function findPreset(name)
  if not name then return nil end
  for _, ps in ipairs(BUILTIN_PRESETS) do
    if ps.name == name then
      local p = Core.defaults()
      for k, v in pairs(ps.params) do p[k] = Core.copy(v) end
      return Core.sanitize(p), false
    end
  end
  local user = prefs().userPresets or {}
  local key = name:match("^%* (.+)$")
  if key and user[key] then return Core.sanitize(user[key]), true, key end
  return nil
end

------------------------------------------------------------------------------
-- Pixel conversion between Aseprite images and core buffers
------------------------------------------------------------------------------

local function colorToTable(c)
  return { r = c.red, g = c.green, b = c.blue, a = c.alpha }
end

local function tableToColor(t)
  return Color { r = t.r, g = t.g, b = t.b, a = t.a or 255 }
end

local function paletteOf(sprite, frame)
  local pals = sprite.palettes
  if frame and frame.frameNumber and pals[frame.frameNumber] then
    return pals[frame.frameNumber]
  end
  return pals[1]
end

-- Read a cel into a core buffer (sprite coordinates)
local function readCel(cel)
  local sprite = cel.sprite
  local img = cel.image
  local pos = cel.position
  local buf = Core.newBuffer(pos.x, pos.y, img.width, img.height)
  local R, G, B, A = buf.r, buf.g, buf.b, buf.a
  local w = img.width
  local mode = img.colorMode
  local pc = app.pixelColor

  if mode == ColorMode.RGB then
    for it in img:pixels() do
      local v = it()
      local i = it.y * w + it.x + 1
      R[i], G[i], B[i], A[i] = pc.rgbaR(v), pc.rgbaG(v), pc.rgbaB(v), pc.rgbaA(v)
    end
  elseif mode == ColorMode.GRAY then
    for it in img:pixels() do
      local v = it()
      local i = it.y * w + it.x + 1
      local g = pc.grayaV(v)
      R[i], G[i], B[i], A[i] = g, g, g, pc.grayaA(v)
    end
  elseif mode == ColorMode.INDEXED then
    local pal = paletteOf(sprite, cel.frame)
    local tidx = sprite.transparentColor
    local cache = {}
    local ncolors = #pal
    for it in img:pixels() do
      local v = it()
      local i = it.y * w + it.x + 1
      if v == tidx or v >= ncolors then
        R[i], G[i], B[i], A[i] = 0, 0, 0, 0
      else
        local c = cache[v]
        if not c then
          local col = pal:getColor(v)
          c = { col.red, col.green, col.blue, col.alpha }
          cache[v] = c
        end
        R[i], G[i], B[i], A[i] = c[1], c[2], c[3], c[4]
      end
    end
  end
  return buf
end

local function clampByte(v)
  v = math.floor(v + 0.5)
  if v < 0 then return 0 elseif v > 255 then return 255 end
  return v
end

-- Nearest palette index matcher (cached)
local function makeIndexMatcher(sprite, frame)
  local pal = paletteOf(sprite, frame)
  local tidx = sprite.transparentColor
  local cols = {}
  for i = 0, #pal - 1 do
    if i ~= tidx then
      local c = pal:getColor(i)
      cols[#cols + 1] = { i, c.red, c.green, c.blue }
    end
  end
  local cache = {}
  return function(r, g, b)
    local key = (r << 16) | (g << 8) | b
    local hit = cache[key]
    if hit then return hit end
    local best, bestD = tidx, math.huge
    for _, c in ipairs(cols) do
      local dr, dg, db = r - c[2], g - c[3], b - c[4]
      local d = dr * dr * 3 + dg * dg * 4 + db * db * 2
      if d < bestD then best, bestD = c[1], d end
    end
    cache[key] = best
    return best
  end
end

-- Convert a buffer to an Aseprite Image in the sprite color mode.
-- Returns image (or nil when fully transparent) and its position.
local function bufferToImage(buf, sprite, frame, matcher)
  local bounds = Core.contentBounds(buf)
  if not bounds then return nil end
  local mode = sprite.colorMode
  local img = Image(bounds.w, bounds.h, mode)
  local pc = app.pixelColor
  local ox, oy = bounds.x - buf.x, bounds.y - buf.y
  local R, G, B, A, bw = buf.r, buf.g, buf.b, buf.a, buf.w
  local tidx = sprite.transparentColor
  if mode == ColorMode.INDEXED then
    img:clear(tidx)
    matcher = matcher or makeIndexMatcher(sprite, frame)
  else
    img:clear(0)
  end
  for y = 0, bounds.h - 1 do
    local row = (y + oy) * bw + ox + 1
    for x = 0, bounds.w - 1 do
      local i = row + x
      local a = clampByte(A[i])
      if a > 0 then
        local r, g, b = clampByte(R[i]), clampByte(G[i]), clampByte(B[i])
        if mode == ColorMode.RGB then
          img:drawPixel(x, y, pc.rgba(r, g, b, a))
        elseif mode == ColorMode.GRAY then
          local v = clampByte(0.299 * r + 0.587 * g + 0.114 * b)
          img:drawPixel(x, y, pc.graya(v, a))
        elseif a >= 128 then
          img:drawPixel(x, y, matcher(r, g, b))
        end
      end
    end
  end
  return img, Point(bounds.x, bounds.y)
end

local function bufferToRGBImage(buf)
  local img = Image(buf.w, buf.h, ColorMode.RGB)
  img:clear(0)
  local pc = app.pixelColor
  local R, G, B, A, w = buf.r, buf.g, buf.b, buf.a, buf.w
  for y = 0, buf.h - 1 do
    for x = 0, w - 1 do
      local i = y * w + x + 1
      local a = clampByte(A[i])
      if a > 0 then
        img:drawPixel(x, y, pc.rgba(clampByte(R[i]), clampByte(G[i]), clampByte(B[i]), a))
      end
    end
  end
  return img
end

------------------------------------------------------------------------------
-- Layer selection
------------------------------------------------------------------------------

-- property access that tolerates older API versions
local function prop(obj, name)
  local ok, v = pcall(function() return obj[name] end)
  if ok then return v end
  return nil
end

local function collectImageLayers(layer, out)
  if layer.isGroup then
    for _, child in ipairs(layer.layers) do collectImageLayers(child, out) end
  elseif layer.isImage and not prop(layer, "isTilemap") and not prop(layer, "isReference") then
    out[#out + 1] = layer
  end
end

local function targetLayers(sprite)
  local list = {}
  local selected = {}
  local range = app.range
  if range and not range.isEmpty and #range.layers > 0 then
    for _, l in ipairs(range.layers) do selected[#selected + 1] = l end
  elseif app.activeLayer then
    selected[1] = app.activeLayer
  end
  local tmp = {}
  for _, l in ipairs(selected) do collectImageLayers(l, tmp) end
  -- keep z-order (bottom to top) and remove duplicates
  local order = {}
  local function walk(layers)
    for _, l in ipairs(layers) do
      if l.isGroup then walk(l.layers) else order[#order + 1] = l end
    end
  end
  walk(sprite.layers)
  -- Aseprite returns a fresh userdata on every access, so layers can't be used
  -- as table keys; compare them with == (the API defines __eq).
  local function contains(t, l)
    for _, x in ipairs(t) do if x == l then return true end end
    return false
  end
  for _, l in ipairs(order) do
    if contains(tmp, l) and not contains(list, l) then
      list[#list + 1] = l
    end
  end
  return list
end

------------------------------------------------------------------------------
-- Rendering helpers shared by preview and generate
------------------------------------------------------------------------------

local function spriteBounds(sprite)
  return { x = 0, y = 0, w = sprite.width, h = sprite.height }
end

-- Returns list of { frameNumber, sourceFrameNumber, t } for current params
local function framePlan(sprite, p, baseFrame)
  local n = math.max(1, math.floor(p.frames))
  local plan = {}
  if p.sourceMode == Core.SOURCE_MODES[2] then
    local last = math.min(#sprite.frames, baseFrame + n - 1)
    local count = last - baseFrame + 1
    for i = 0, count - 1 do
      plan[#plan + 1] = { frame = baseFrame + i, src = baseFrame + i, t = i / count }
    end
  else
    for i = 0, n - 1 do
      plan[#plan + 1] = { frame = baseFrame + i, src = baseFrame, t = i / n }
    end
  end
  return plan
end

-- `lk` identifies the layer inside the cache (its index in the target list)
local function renderLayerFrame(sprite, layer, lk, srcFrame, p, t, cache)
  local key = lk .. "#" .. srcFrame
  local entry = cache and cache[key]
  if entry == nil then
    local cel = layer:cel(srcFrame)
    if cel then
      local buf = readCel(cel)
      entry = { buf = buf, box = Core.contentBounds(buf), opacity = cel.opacity }
    else
      entry = false
    end
    if cache then cache[key] = entry end
  end
  if not entry or not entry.box then return nil end
  local region = Core.renderRegion(entry.buf, p, spriteBounds(sprite))
  if not region then return nil end
  return Core.render(entry.buf, p, t, region, entry.box), entry.opacity
end

------------------------------------------------------------------------------
-- Generate
------------------------------------------------------------------------------

local function generate(sprite, layers, p, baseFrame)
  local plan = framePlan(sprite, p, baseFrame)
  if #plan == 0 then return 0 end
  local srcCache = {}
  -- Read the generate-mode source cels BEFORE touching anything
  for li, layer in ipairs(layers) do
    local cel = layer:cel(baseFrame)
    if cel then
      local buf = readCel(cel)
      srcCache[li .. "#" .. baseFrame] =
        { buf = buf, box = Core.contentBounds(buf), opacity = cel.opacity }
    end
  end

  local written = 0
  app.transaction(function()
    local generateMode = p.sourceMode ~= Core.SOURCE_MODES[2]
    if generateMode then
      local last = plan[#plan].frame
      while #sprite.frames < last do
        sprite:newEmptyFrame(#sprite.frames + 1)
      end
      for _, step in ipairs(plan) do
        sprite.frames[step.frame].duration = p.duration / 1000
      end
    end
    local matcher = nil
    if sprite.colorMode == ColorMode.INDEXED then
      matcher = makeIndexMatcher(sprite, sprite.frames[baseFrame])
    end
    for li, layer in ipairs(layers) do
      local hasSource = (not generateMode) or srcCache[li .. "#" .. baseFrame]
      for _, step in ipairs(hasSource and plan or {}) do
        local cache = generateMode and srcCache or nil
        local buf, opacity = renderLayerFrame(sprite, layer, li, step.src, p, step.t, cache)
        local existing = layer:cel(step.frame)
        if buf then
          local img, pos = bufferToImage(buf, sprite, sprite.frames[step.frame], matcher)
          if existing then sprite:deleteCel(existing) end
          if img then
            local cel = sprite:newCel(layer, step.frame, img, pos)
            cel.opacity = opacity or 255
            written = written + 1
          end
        elseif generateMode and existing then
          sprite:deleteCel(existing)
        end
      end
    end
  end)
  app.refresh()
  return written
end

------------------------------------------------------------------------------
-- Dialog
------------------------------------------------------------------------------

local PREVIEW_W, PREVIEW_H = 240, 180

local function indexOf(list, v)
  for i, x in ipairs(list) do if x == v then return i end end
  return nil
end

local function showDialog()
  local sprite = app.activeSprite
  if not sprite then
    app.alert("Wave Warp: open a sprite first.")
    return
  end
  local layers = targetLayers(sprite)
  if #layers == 0 then
    app.alert("Wave Warp: select at least one image layer (groups are supported).")
    return
  end
  local baseFrame = (app.activeFrame and app.activeFrame.frameNumber) or 1

  local pr = prefs()
  local params = Core.sanitize(pr.lastParams)

  local dlg
  local timer
  local playing = true
  local zoom = "Fit"
  local preview = { frames = {}, idx = 1, count = 1, srcCache = {}, dirty = true }

  local function invalidate(keepSources)
    preview.frames = {}
    if not keepSources then preview.srcCache = {} end
    preview.dirty = true
  end

  local function previewFrame(i)
    local f = preview.frames[i]
    if f then return f end
    local plan = framePlan(sprite, params, baseFrame)
    preview.count = math.max(1, #plan)
    local step = plan[i] or plan[1]
    local comp = Core.newBuffer(0, 0, sprite.width, sprite.height)
    if step then
      for li, layer in ipairs(layers) do
        if layer.isVisible then
          local buf, opacity = renderLayerFrame(sprite, layer, li, step.src, params, step.t, preview.srcCache)
          if buf then
            Core.over(comp, buf, (opacity or 255) * (layer.opacity or 255) / 255)
          end
        end
      end
    end
    f = bufferToRGBImage(comp)
    preview.frames[i] = f
    return f
  end

  local function updateFrameLabel()
    if dlg then
      dlg:modify { id = "frameLabel", text = string.format("Frame %d / %d", preview.idx, preview.count) }
    end
  end

  local function paint(ev)
    local gc = ev.context
    local cw, ch = gc.width, gc.height
    gc.antialias = false
    -- checkerboard
    local cs = 8
    for y = 0, ch - 1, cs do
      for x = 0, cw - 1, cs do
        local odd = ((x // cs) + (y // cs)) % 2 == 1
        gc.color = odd and Color { r = 204, g = 204, b = 204 } or Color { r = 240, g = 240, b = 240 }
        gc:fillRect(Rectangle(x, y, cs, cs))
      end
    end
    if preview.dirty then
      preview.count = math.max(1, #framePlan(sprite, params, baseFrame))
      if preview.idx > preview.count then preview.idx = 1 end
      preview.dirty = false
    end
    local img = previewFrame(preview.idx)
    local sw, sh = img.width, img.height
    local scale
    if zoom == "Fit" then
      scale = math.min(cw / sw, ch / sh)
      if scale >= 1 then scale = math.floor(scale) end
    else
      scale = tonumber(zoom:match("(%d+)")) or 1
    end
    local dw, dh = math.max(1, math.floor(sw * scale)), math.max(1, math.floor(sh * scale))
    local dx, dy = math.floor((cw - dw) / 2), math.floor((ch - dh) / 2)
    gc:drawImage(img, Rectangle(0, 0, sw, sh), Rectangle(dx, dy, dw, dh))
    gc.color = Color { r = 90, g = 90, b = 90 }
    gc:strokeRect(Rectangle(dx - 1, dy - 1, dw + 2, dh + 2))
  end

  local function restartTimer()
    if not Timer then return end
    if timer then timer:stop() end
    timer = Timer {
      interval = math.max(0.02, params.duration / 1000),
      ontick = function()
        if not playing or not dlg then return end
        preview.idx = (preview.idx % preview.count) + 1
        dlg:repaint()
        updateFrameLabel()
      end,
    }
    if playing then timer:start() end
  end

  -- read widgets into params
  local function readParams()
    local d = dlg.data
    params.waveType = d.waveType
    params.height = d.height
    params.width = d.width
    params.direction = d.direction
    params.speed = d.speed
    params.phase = d.phase
    params.seed = math.floor(tonumber(d.seed) or 1)
    params.pinning = d.pinning
    params.pinFalloff = d.pinFalloff
    params.edgeMode = d.edgeMode
    params.antialias = d.antialias
    params.shading = d.shading
    params.shadingMode = d.shadingMode
    params.lightAngle = d.lightAngle
    params.highlight = d.highlight
    params.shadow = d.shadow
    params.bands = d.bands
    params.highlightColor = colorToTable(d.highlightColor)
    params.shadowColor = colorToTable(d.shadowColor)
    params.sourceMode = d.sourceMode
    params.frames = math.max(1, math.min(256, math.floor(tonumber(d.frames) or 12)))
    params.duration = math.max(10, math.floor(tonumber(d.duration) or 100))
  end

  local function updateEnabled()
    local isNoise = params.waveType == "Noise" or params.waveType == "Smooth Noise"
    dlg:modify { id = "seed", enabled = isNoise }
    dlg:modify { id = "pinFalloff", enabled = params.pinning ~= "None" }
    local sh = params.shading
    for _, id in ipairs { "shadingMode", "lightAngle", "highlight", "shadow",
                          "highlightColor", "shadowColor" } do
      dlg:modify { id = id, enabled = sh }
    end
    dlg:modify { id = "bands", enabled = sh and params.shadingMode == "Detailed" }
    dlg:modify { id = "phase", enabled = not isNoise }
  end

  local function onChange()
    local oldDuration = params.duration
    readParams()
    invalidate(true)
    updateEnabled()
    if params.duration ~= oldDuration then restartTimer() end
    dlg:repaint()
    updateFrameLabel()
  end

  local function writeWidgets(p)
    dlg:modify { id = "waveType", option = p.waveType }
    dlg:modify { id = "height", value = p.height }
    dlg:modify { id = "width", value = p.width }
    dlg:modify { id = "direction", value = p.direction }
    dlg:modify { id = "speed", value = p.speed }
    dlg:modify { id = "phase", value = p.phase }
    dlg:modify { id = "seed", text = tostring(p.seed) }
    dlg:modify { id = "pinning", option = p.pinning }
    dlg:modify { id = "pinFalloff", value = p.pinFalloff }
    dlg:modify { id = "edgeMode", option = p.edgeMode }
    dlg:modify { id = "antialias", selected = p.antialias }
    dlg:modify { id = "shading", selected = p.shading }
    dlg:modify { id = "shadingMode", option = p.shadingMode }
    dlg:modify { id = "lightAngle", value = p.lightAngle }
    dlg:modify { id = "highlight", value = p.highlight }
    dlg:modify { id = "shadow", value = p.shadow }
    dlg:modify { id = "bands", value = p.bands }
    dlg:modify { id = "highlightColor", color = tableToColor(p.highlightColor) }
    dlg:modify { id = "shadowColor", color = tableToColor(p.shadowColor) }
    dlg:modify { id = "sourceMode", option = p.sourceMode }
    dlg:modify { id = "frames", text = tostring(p.frames) }
    dlg:modify { id = "duration", text = tostring(p.duration) }
    onChange()
    restartTimer()
  end

  local function refreshPresetList(select)
    dlg:modify { id = "preset", options = presetNames() }
    if select then dlg:modify { id = "preset", option = select } end
  end

  dlg = Dialog {
    title = "Wave Warp",
    onclose = function()
      if timer then timer:stop() end
      pr.lastParams = Core.copy(params)
      dlg = nil
    end,
  }

  dlg:canvas {
    id = "preview", width = PREVIEW_W, height = PREVIEW_H,
    onpaint = paint,
  }
  dlg:newrow()
  dlg:label { id = "frameLabel", text = "Frame 1 / 1" }
  dlg:button { id = "prev", text = "<", onclick = function()
      preview.idx = ((preview.idx - 2) % preview.count) + 1
      dlg:repaint(); updateFrameLabel()
    end }
  dlg:button { id = "play", text = "Pause", onclick = function()
      playing = not playing
      dlg:modify { id = "play", text = playing and "Pause" or "Play" }
      if timer then
        if playing then timer:start() else timer:stop() end
      end
    end }
  dlg:button { id = "next", text = ">", onclick = function()
      preview.idx = (preview.idx % preview.count) + 1
      dlg:repaint(); updateFrameLabel()
    end }
  dlg:combobox { id = "zoom", label = "Zoom", option = "Fit",
    options = { "Fit", "1x", "2x", "3x", "4x", "6x", "8x" },
    onchange = function() zoom = dlg.data.zoom; dlg:repaint() end }

  dlg:separator { text = "Presets" }
  dlg:combobox { id = "preset", label = "Preset", options = presetNames() }
  dlg:button { text = "Load", onclick = function()
      local p = findPreset(dlg.data.preset)
      if p then
        -- keep the animation source mode the user picked
        p.sourceMode = params.sourceMode
        params = p
        writeWidgets(params)
      end
    end }
  dlg:button { text = "Save...", onclick = function()
      local nd = Dialog { title = "Save Wave Warp preset" }
      nd:entry { id = "name", label = "Name", text = "" }
      nd:button { id = "ok", text = "Save", focus = true }
      nd:button { id = "cancel", text = "Cancel" }
      nd:show()
      local name = nd.data.ok and nd.data.name or nil
      if name and name:match("%S") then
        name = name:gsub("^%s+", ""):gsub("%s+$", "")
        prefs().userPresets[name] = Core.copy(params)
        refreshPresetList("* " .. name)
      end
    end }
  dlg:button { text = "Delete", onclick = function()
      local _, isUser, key = findPreset(dlg.data.preset)
      if isUser and key then
        prefs().userPresets[key] = nil
        refreshPresetList()
      else
        app.alert("Only your own presets (marked with *) can be deleted.")
      end
    end }

  dlg:separator { text = "Wave" }
  dlg:combobox { id = "waveType", label = "Wave Type", option = params.waveType,
    options = Core.WAVE_TYPES, onchange = onChange }
  dlg:slider { id = "height", label = "Wave Height", min = 0, max = 64,
    value = params.height, onchange = onChange }
  dlg:slider { id = "width", label = "Wave Width", min = 1, max = 512,
    value = params.width, onchange = onChange }
  dlg:slider { id = "direction", label = "Direction", min = 0, max = 359,
    value = params.direction, onchange = onChange }
  dlg:slider { id = "speed", label = "Wave Speed", min = -10, max = 10,
    value = params.speed, onchange = onChange }
  dlg:slider { id = "phase", label = "Phase", min = 0, max = 359,
    value = params.phase, onchange = onChange }
  dlg:number { id = "seed", label = "Noise Seed", text = tostring(params.seed),
    decimals = 0, onchange = onChange }

  dlg:separator { text = "Pinning" }
  dlg:combobox { id = "pinning", label = "Pinning", option = params.pinning,
    options = Core.PIN_TYPES, onchange = onChange }
  dlg:slider { id = "pinFalloff", label = "Pin Falloff %", min = 5, max = 100,
    value = params.pinFalloff, onchange = onChange }

  dlg:separator { text = "Rendering" }
  dlg:combobox { id = "edgeMode", label = "Edges", option = params.edgeMode,
    options = Core.EDGE_MODES, onchange = onChange }
  dlg:check { id = "antialias", label = "Anti-aliasing", text = "Smooth sampling",
    selected = params.antialias, onclick = onChange }

  dlg:separator { text = "Shading" }
  dlg:check { id = "shading", label = "Shading", text = "Enable light & shadow",
    selected = params.shading, onclick = onChange }
  dlg:combobox { id = "shadingMode", label = "Mode", option = params.shadingMode,
    options = Core.SHADING_MODES, onchange = onChange }
  dlg:slider { id = "lightAngle", label = "Light Angle", min = 0, max = 359,
    value = params.lightAngle, onchange = onChange }
  dlg:slider { id = "highlight", label = "Highlight %", min = 0, max = 100,
    value = params.highlight, onchange = onChange }
  dlg:slider { id = "shadow", label = "Shadow %", min = 0, max = 100,
    value = params.shadow, onchange = onChange }
  dlg:slider { id = "bands", label = "Detail Bands", min = 1, max = 8,
    value = params.bands, onchange = onChange }
  dlg:color { id = "highlightColor", label = "Light Color",
    color = tableToColor(params.highlightColor), onchange = onChange }
  dlg:color { id = "shadowColor", label = "Shadow Color",
    color = tableToColor(params.shadowColor), onchange = onChange }

  dlg:separator { text = "Animation" }
  dlg:combobox { id = "sourceMode", label = "Source", option = params.sourceMode,
    options = Core.SOURCE_MODES, onchange = onChange }
  dlg:number { id = "frames", label = "Frames", text = tostring(params.frames),
    decimals = 0, onchange = onChange }
  dlg:number { id = "duration", label = "Duration (ms)", text = tostring(params.duration),
    decimals = 0, onchange = onChange }
  dlg:label { label = "Layers", text = (#layers == 1) and layers[1].name
    or (#layers .. " layers") }

  dlg:separator()
  dlg:button { id = "generate", text = "Generate", onclick = function()
      readParams()
      local plan = framePlan(sprite, params, baseFrame)
      local n = generate(sprite, layers, params, baseFrame)
      pr.lastParams = Core.copy(params)
      invalidate(false)
      dlg:repaint()
      if n == 0 then
        app.alert("Wave Warp: nothing was generated (the selected layers have no "
          .. "pixels on the source frame).")
      else
        app.activeFrame = sprite.frames[baseFrame]
        dlg:modify { id = "status", text = string.format(
          "Generated %d cel(s) over %d frame(s). Ctrl+Z undoes it in one step.",
          n, #plan) }
      end
    end }
  dlg:button { id = "reset", text = "Reset", onclick = function()
      local sm = params.sourceMode
      params = Core.defaults()
      params.sourceMode = sm
      writeWidgets(params)
      preview.idx = 1
    end }
  dlg:button { id = "close", text = "Close", onclick = function() dlg:close() end }
  dlg:newrow()
  dlg:label { id = "status", text = "Generate replaces the cels on the target frames." }

  readParams()
  updateEnabled()
  preview.count = math.max(1, #framePlan(sprite, params, baseFrame))
  updateFrameLabel()
  restartTimer()
  dlg:show { wait = false }
end

------------------------------------------------------------------------------
-- Plugin entry points
------------------------------------------------------------------------------

function init(plugin)
  pluginRef = plugin
  Core = dofile(app.fs.joinPath(plugin.path, "core.lua"))
  plugin:newCommand {
    id = "WaveWarp",
    title = "Wave Warp...",
    group = "edit_fx",
    onenabled = function() return app.activeSprite ~= nil end,
    onclick = showDialog,
  }
end

function exit(plugin)
end

-- exported for tests
return {
  _setCore = function(c) Core = c end,
  _setPlugin = function(p) pluginRef = p end,
  framePlan = function(...) return framePlan(...) end,
  generate = function(...) return generate(...) end,
  readCel = function(...) return readCel(...) end,
  bufferToImage = function(...) return bufferToImage(...) end,
  targetLayers = function(...) return targetLayers(...) end,
  showDialog = function(...) return showDialog(...) end,
  presets = BUILTIN_PRESETS,
}
