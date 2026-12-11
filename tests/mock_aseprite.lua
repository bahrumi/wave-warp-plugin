-- Minimal mock of the Aseprite scripting API, enough to exercise the plugin
-- headlessly with a plain Lua 5.4 interpreter.

local M = {}

ColorMode = { RGB = 0, GRAY = 1, INDEXED = 2 }

local pc = {}
function pc.rgba(r, g, b, a) return r | (g << 8) | (b << 16) | ((a or 255) << 24) end
function pc.rgbaR(v) return v & 0xff end
function pc.rgbaG(v) return (v >> 8) & 0xff end
function pc.rgbaB(v) return (v >> 16) & 0xff end
function pc.rgbaA(v) return (v >> 24) & 0xff end
function pc.graya(v, a) return v | ((a or 255) << 8) end
function pc.grayaV(v) return v & 0xff end
function pc.grayaA(v) return (v >> 8) & 0xff end

function Point(x, y) return { x = x, y = y } end
function Rectangle(x, y, w, h) return { x = x, y = y, width = w, height = h } end
function Color(t)
  return { red = t.r or t.red or 0, green = t.g or t.green or 0,
           blue = t.b or t.blue or 0, alpha = t.a or t.alpha or 255 }
end

local ImageMT = {}
ImageMT.__index = ImageMT
function Image(w, h, mode)
  local img = setmetatable({ width = w, height = h, colorMode = mode or ColorMode.RGB, px = {} }, ImageMT)
  img:clear(0)
  return img
end
function ImageMT:clear(v) for i = 1, self.width * self.height do self.px[i] = v or 0 end end
function ImageMT:getPixel(x, y) return self.px[y * self.width + x + 1] end
function ImageMT:drawPixel(x, y, v)
  assert(math.type(x) == "integer" and math.type(y) == "integer", "non-integer pixel coords")
  assert(x >= 0 and y >= 0 and x < self.width and y < self.height, "drawPixel out of bounds")
  self.px[y * self.width + x + 1] = v
end
function ImageMT:pixels()
  local i = 0
  local n = self.width * self.height
  local it = setmetatable({}, { __call = function(t) return self.px[t._i] end })
  return function()
    i = i + 1
    if i > n then return nil end
    it._i = i
    it.x = (i - 1) % self.width
    it.y = (i - 1) // self.width
    return it
  end
end

-- Palette
local function newPalette(colors)
  local pal = { colors = colors }
  setmetatable(pal, { __len = function(t) return #t.colors end })
  function pal:getColor(i) local c = self.colors[i + 1]; return Color { r = c[1], g = c[2], b = c[3], a = c[4] or 255 } end
  return pal
end
M.newPalette = newPalette

-- Sprite / Layer / Cel
function M.newSprite(w, h, mode)
  local sprite = { width = w, height = h, colorMode = mode or ColorMode.RGB,
                   frames = {}, layers = {}, transparentColor = 0 }
  sprite.palettes = { newPalette({ {0,0,0,0}, {0,0,0}, {255,255,255}, {255,0,0}, {0,255,0}, {0,0,255}, {128,128,128} }) }
  local function addFrame(at)
    table.insert(sprite.frames, at, { duration = 0.1 })
    for i, f in ipairs(sprite.frames) do f.frameNumber = i end
    for _, l in ipairs(sprite.allLayers or {}) do
      local nc = {}
      for fn, c in pairs(l.cels) do
        local nf = (fn >= at) and fn + 1 or fn
        nc[nf] = c
        c.frame = sprite.frames[nf]
      end
      l.cels = nc
    end
    return sprite.frames[at]
  end
  sprite.allLayers = {}
  addFrame(1)
  function sprite:newEmptyFrame(n) return addFrame(n) end
  function sprite:newCel(layer, frame, image, pos)
    local fn = type(frame) == "table" and frame.frameNumber or frame
    local cel = { sprite = sprite, layer = layer, image = image, position = pos or Point(0, 0),
                  frame = sprite.frames[fn], opacity = 255 }
    cel.bounds = Rectangle(cel.position.x, cel.position.y, image.width, image.height)
    layer.cels[fn] = cel
    return cel
  end
  function sprite:deleteCel(cel)
    for fn, c in pairs(cel.layer.cels) do if c == cel then cel.layer.cels[fn] = nil end end
  end
  function sprite:newLayer(name, parent)
    local l = { name = name, isImage = true, isGroup = false, isVisible = true, opacity = 255,
                cels = {}, sprite = sprite }
    function l:cel(fn) return self.cels[fn] end
    table.insert(parent and parent.layers or sprite.layers, l)
    table.insert(sprite.allLayers, l)
    return l
  end
  function sprite:newGroup(name)
    local g = { name = name, isImage = false, isGroup = true, isVisible = true, opacity = 255, layers = {} }
    table.insert(sprite.layers, g)
    return g
  end
  return sprite
end

-- app
app = {
  alerts = {},
  pixelColor = pc,
  range = { isEmpty = true, layers = {} },
  fs = { joinPath = function(a, b) return a .. "/" .. b end },
}
function app.alert(msg) table.insert(app.alerts, msg) end
function app.transaction(a, b)
  app.transactions = (app.transactions or 0) + 1
  if type(a) == "function" then return a() else return b() end
end
function app.refresh() end

-- Timer
Timer = function(t)
  local tm = { interval = t.interval, ontick = t.ontick, running = false }
  function tm:start() self.running = true end
  function tm:stop() self.running = false end
  M.lastTimer = tm
  return tm
end

-- Dialog
function Dialog(opts)
  if type(opts) == "string" then opts = { title = opts } end
  local d = { opts = opts or {}, widgets = {}, order = {} }
  local function add(kind, t)
    t = t or {}
    t.kind = kind
    t.tab = d.activeTab
    if t.id then d.widgets[t.id] = t end
    table.insert(d.order, t)
    return d
  end
  for _, k in ipairs { "canvas", "label", "button", "combobox", "slider", "number",
                       "check", "color", "entry", "separator" } do
    d[k] = function(self, t) return add(k, t) end
  end
  function d:newrow() return self end
  function d:tab(t)
    self.activeTab = t.text
    return self
  end
  function d:endtabs(t)
    self.activeTab = nil
    self.selectedTab = t.selected
    return self
  end
  function d:modify(t)
    local w = self.widgets[t.id]
    assert(w, "modify: unknown widget " .. tostring(t.id))
    for k, v in pairs(t) do w[k] = v end
  end
  function d:repaint()
    for _, w in ipairs(self.order) do
      if w.kind == "canvas" and w.onpaint then
        local gc = { width = w.width, height = w.height, antialias = true, draws = 0 }
        function gc:fillRect() end
        function gc:strokeRect() end
        function gc:drawImage(img, src, dst)
          assert(img.width and src.width and dst.width, "bad drawImage args")
          self.draws = self.draws + 1
        end
        w.onpaint({ context = gc })
        M.lastPaint = gc
      end
    end
  end
  function d:show(opts)
    self.shown = true
    self.showOptions = opts
    self:repaint()
    return self
  end
  function d:close()
    if self.opts.onclose then self.opts.onclose() end
    self.closed = true
  end
  setmetatable(d, { __index = function(self, k)
    if k == "data" then
      local data = {}
      for id, w in pairs(self.widgets) do
        if w.kind == "combobox" then data[id] = w.option or (w.options and w.options[1])
        elseif w.kind == "slider" then data[id] = w.value
        elseif w.kind == "number" then data[id] = tonumber(w.text)
        elseif w.kind == "check" then data[id] = w.selected or false
        elseif w.kind == "color" then data[id] = w.color
        elseif w.kind == "entry" then data[id] = w.text
        elseif w.kind == "button" then data[id] = w.pressed or false
        end
      end
      return data
    end
  end })
  M.lastDialog = d
  M.dialogs = M.dialogs or {}
  table.insert(M.dialogs, d)
  return d
end

return M
