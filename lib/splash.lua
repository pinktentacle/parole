-- the opening: a phrase is spoken, its wave drawn as it goes; above each
-- syllable a dot rises at its pitch. The words fade, a staff draws in, the
-- dots fall onto it and become notes; each note, played, throws up a
-- letter of the title. Silent; any key skips it.

local Title = include("lib/title")

local S = {}

S.DUR = 3.4
local WORD = "parole"
local SC = 3
local TY = 2
local WAVE0, WAVE_T = 0.05, 1.0
local STAFF = { 38, 41, 44, 47, 50 }
-- the six syllables: where, how loud, how wide, the pitch said (y) and the
-- note it becomes (a step on the staff)
local SYL = {
  { x = 15, a = 0.8, w = 5, py = 19, step = 2 },
  { x = 33, a = 0.55, w = 4, py = 15, step = 4 },
  { x = 51, a = 1.0, w = 6, py = 21, step = 1 },
  { x = 70, a = 0.7, w = 4, py = 13, step = 5 },
  { x = 89, a = 0.85, w = 5, py = 17, step = 3 },
  { x = 109, a = 0.6, w = 7, py = 25, step = -1 },
}
local DROP0, DROP = 1.3, 0.35
local PLAY0, PLAY_STEP, FLY = 1.85, 0.15, 0.3

local function ease(x) x = util.clamp(x, 0, 1); return 1 - (1 - x) ^ 3 end
local function lv(x) return util.clamp(math.floor(x + 0.5), 0, 15) end

local cells, x0
local function layout()
  if cells then return end
  cells = Title.cell_list(WORD, SC)
  x0 = math.floor(64 - Title.cells(WORD) * SC / 2)
end

local function wave_at(x)
  local a = 0.06 * math.abs(math.sin(x * 3.1))
  for k, s in ipairs(SYL) do
    local u = (x - s.x) / s.w
    a = a + s.a * math.exp(-u * u) * (0.6 + 0.4 * math.abs(math.sin(x * 1.7 + k)))
  end
  return math.min(a, 1)
end

local function staff_y(step) return 44 - step * 1.5 end

local function head(x, y, l)
  screen.level(lv(l))
  x, y = math.floor(x + 0.5), math.floor(y + 0.5)
  screen.rect(x - 1, y - 1, 3, 3)
  screen.rect(x - 2, y, 5, 1)
  screen.fill()
  screen.move(x + 2.5, y)
  screen.line(x + 2.5, y - 7)
  screen.stroke()
end

function S.draw(t)
  layout()
  screen.clear()
  screen.line_width(1)
  local fade = 1
  if t > S.DUR - 0.35 then fade = util.clamp((S.DUR - t) / 0.35, 0, 1) end
  -- the spoken wave, drawn as it is said, then fading
  local headx = 6 + util.clamp((t - WAVE0) / WAVE_T, 0, 1) * 116
  local wf = util.clamp(1 - (t - 1.05) / 0.45, 0, 1)
  if wf > 0 then
    for x = 6, math.floor(headx) do
      local h = math.floor(wave_at(x) * 11 + 0.5)
      if h > 0 then
        screen.level(lv((3 + 7 * wave_at(x)) * wf))
        screen.move(x + 0.5, 30 - h - 0.5)
        screen.line(x + 0.5, 30 + h + 0.5)
        screen.stroke()
      end
    end
    if t < WAVE0 + WAVE_T then
      screen.level(15)
      screen.rect(math.floor(headx), 18, 1, 25)
      screen.fill()
    end
  end
  -- the staff, drawn in
  if t > 1.1 then
    local a = util.clamp((t - 1.1) / 0.4, 0, 1)
    screen.level(lv(3 * fade))
    for _, y in ipairs(STAFF) do
      screen.move(2, y + 0.5)
      screen.line(2 + a * 124, y + 0.5)
    end
    screen.stroke()
  end
  -- the dots: risen at their pitch, then fallen onto the staff as notes
  for i, s in ipairs(SYL) do
    local born = WAVE0 + (s.x - 6) / 116 * WAVE_T
    if t >= born then
      local a = t - born
      local d0 = DROP0 + (i - 1) * 0.04
      local e = ease((t - d0) / DROP)
      local y = s.py + (staff_y(s.step) - s.py) * e
      local tp = PLAY0 + (i - 1) * PLAY_STEP
      local flash = (t >= tp) and math.exp(-(t - tp) / 0.15) or 0
      if e < 0.6 then
        local r = 1.5 + 1.5 * math.exp(-a / 0.12)
        screen.level(lv((9 + 6 * math.exp(-a / 0.2)) * fade))
        screen.move(s.x + r, y)
        screen.circle(s.x, y, r)
        screen.fill()
        if a < 0.3 then
          screen.level(lv(8 * (1 - a / 0.3) * fade))
          screen.move(s.x + r + 1 + a * 20, y)
          screen.circle(s.x, y, r + 1 + a * 20)
          screen.stroke()
        end
      else
        head(s.x, y, (9 + 6 * flash - ((t > PLAY0 + 6 * PLAY_STEP + 0.3) and 4 or 0)) * fade)
      end
    end
  end
  -- each note, played, throws up its letter
  for n, c in ipairs(cells) do
    local i = c[3]
    local s = SYL[i]
    local tp = PLAY0 + (i - 1) * PLAY_STEP + (n % 7) * 0.012
    if t >= tp then
      local a = t - tp
      local tx, ty = x0 + c[1], TY + c[2]
      local sx, sy = s.x, staff_y(s.step)
      if a < FLY then
        local e = ease(a / FLY)
        local x = sx + (tx - sx) * e
        local y = sy + (ty - sy) * e - math.sin(e * math.pi) * 6
        screen.level(lv(12 * fade))
        screen.rect(math.floor(x + 0.5), math.floor(y + 0.5), 2, 2)
        screen.fill()
      else
        local land = math.exp(-(a - FLY) / 0.12)
        screen.level(lv((11 + 4 * land) * fade))
        screen.rect(tx, ty, SC, SC)
        screen.fill()
      end
    end
  end
  -- the line under it
  local t_sub = PLAY0 + 6 * PLAY_STEP + 0.2
  if t > t_sub then
    local a = util.clamp((t - t_sub) / 0.4, 0, 1)
    screen.font_face(1)
    screen.font_size(8)
    screen.level(lv(6 * a * fade))
    screen.move(64, 62)
    screen.text_center("say it until it sings")
  end
  screen.update()
end

return S
