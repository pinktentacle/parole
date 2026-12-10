-- the screen: listening, then the phrase turning into music.
--
--   listening  the voice as it is heard (its level, and its pitch as dots),
--              the last phrase in brackets: what K3 takes
--   playing    the phrase across the loop: at first its outline and its
--              syllables, dots at their pitch; as it is repeated the words
--              fade and the dots stay; with the instrument the dots settle
--              on a staff and become notes; then the chords, stacked bars
--              under it; then the rhythm, along the bottom

local V = {}

local X0, W = 4, 120
local STAFF = { 17, 21, 25, 29, 33 }
local SC = 25            -- the staff's middle line

local function lv(x) return util.clamp(math.floor(x + 0.5), 0, 15) end
local function ease(x) x = util.clamp(x, 0, 1); return x * x * (3 - 2 * x) end

local function text(x, y, s, l, align)
  screen.level(lv(l))
  screen.move(x, y)
  if align == "r" then screen.text_right(s)
  elseif align == "c" then screen.text_center(s)
  else screen.text(s) end
end

local function px(x, y, l)
  screen.level(lv(l))
  screen.rect(math.floor(x + 0.5), math.floor(y + 0.5), 1, 1)
  screen.fill()
end

local function dot(x, y, r, l)
  screen.level(lv(l))
  screen.move(x + r, y)
  screen.circle(x, y, r)
  screen.fill()
end

local function ring(x, y, r, l)
  screen.level(lv(l))
  screen.move(x + r, y)
  screen.circle(x, y, r)
  screen.stroke()
end

-- the morphs, eased from frame to frame
local st = { mm = 0, mc = 0, md = 0 }
function V.reset() st.mm, st.mc, st.md = 0, 0, 0 end

-- ------------------------------------------------------------------------
-- listening

local function mic_glyph(d, now)
  if d.demo then
    -- a little mouth
    local open = d.speaking and (1 + math.abs(math.sin(now * 17)) * 2) or 1
    screen.level(lv(d.speaking and 14 or 7))
    -- (lines, not curves: a filled curve breaks the screen's cairo build)
    screen.move(0, 4)
    screen.line(2, 4 - open)
    screen.line(5, 4 - open)
    screen.line(7, 4)
    screen.line(5, 4 + open)
    screen.line(2, 4 + open)
    screen.close()
    screen.fill()
  else
    local r = 1.5 + util.clamp(d.level * 2, 0, 1.6)
    dot(3, 4, r, 5 + 10 * util.clamp(d.level * 2, 0, 1))
  end
end

function V.listen(d, now)
  mic_glyph(d, now)
  text(10, 7, d.title, 10)
  if d.back then text(127, 7, "K2: back", 3, "r")
  elseif not d.demo then text(127, 7, "E2: demo", 3, "r") end
  -- the voice as heard: the level mirrored about a line, the pitch as dots
  local cy = 33
  local cand = d.cand
  for c = 1, #d.cols do
    local col = d.cols[c]
    local x = X0 + c - 1
    local inside = cand and c >= cand[1] and c <= cand[2]
    local e = col.e
    if e > 0.02 then
      local h = math.floor(e * 11 + 0.5)
      screen.level(lv((inside and 6 or 2) + (inside and 7 or 5) * e))
      screen.move(x + 0.5, cy - h - 0.5)
      screen.line(x + 0.5, cy + h + 0.5)
      screen.stroke()
    else
      px(x, cy, 1)
    end
    if col.p then
      local y = util.clamp(31 - (col.p - 57) * 1.1, 12, 50)
      px(x, y, inside and 15 or 7)
    end
  end
  -- what K3 takes
  if cand then
    local a, b = X0 + cand[1] - 2, X0 + cand[2]
    local l = d.taking and (8 + 7 * math.abs(math.sin(now * 12))) or 6
    screen.level(lv(l))
    for _, x in ipairs({ a, b }) do
      screen.move(x + 0.5, 13)
      screen.line(x + 0.5, 53)
      screen.stroke()
    end
    screen.move(a + 0.5, 13.5); screen.line(a + 3, 13.5)
    screen.move(a + 0.5, 52.5); screen.line(a + 3, 52.5)
    screen.move(b + 0.5, 13.5); screen.line(b - 2, 13.5)
    screen.move(b + 0.5, 52.5); screen.line(b - 2, 52.5)
    screen.stroke()
    if b - a > 16 and not d.taking then text((a + b) / 2, 20, "K3", 6, "c") end
  end
  -- what to do
  local w = 0.5 + 0.5 * math.sin(now * 3)
  if d.quote then text(64, 56, d.quote, 9, "c") end
  text(64, 63, d.hint, 4 + 4 * w, "c")
end

-- ------------------------------------------------------------------------
-- playing

local function xof(d, tau) return X0 + ((tau - (d.off or 0)) % d.L) / d.L * W end

local function head(x, y, l)
  screen.level(lv(l))
  x, y = math.floor(x + 0.5), math.floor(y + 0.5)
  screen.rect(x - 1, y - 1, 3, 3)
  screen.rect(x - 2, y, 5, 1)
  screen.fill()
end

local function note_glyph(x, y, l)
  head(x, y, l)
  screen.level(lv(l * 0.8))
  local xi, yi = math.floor(x + 0.5), math.floor(y + 0.5)
  if y >= SC then
    screen.move(xi + 2.5, yi)
    screen.line(xi + 2.5, yi - 8)
  else
    screen.move(xi - 1.5, yi)
    screen.line(xi - 1.5, yi + 8)
  end
  screen.stroke()
  -- ledger lines above or below the staff
  screen.level(lv(l * 0.4))
  local ly = 13
  while y <= ly + 1 and ly >= 5 do
    screen.move(xi - 3, ly + 0.5); screen.line(xi + 4, ly + 0.5)
    ly = ly - 4
  end
  ly = 37
  while y >= ly - 1 and ly <= 49 do
    screen.move(xi - 3, ly + 0.5); screen.line(xi + 4, ly + 0.5)
    ly = ly + 4
  end
  screen.stroke()
end

local STAGE_NAME = { "the voice", "", "+ chords", "+ rhythm" }

local function header(d, now)
  for i = 1, 4 do
    local x = 1 + (i - 1) * 4
    local l
    if i == d.stage then l = 13
    elseif i < d.stage then l = 6
    else l = 2 end
    if d.want and i == d.want and i ~= d.stage and math.floor(now * 4) % 2 == 0 then l = 10 end
    screen.level(l)
    screen.rect(x, 2, 3, 3)
    screen.fill()
  end
  local name = STAGE_NAME[d.stage]
  if d.stage == 2 then name = "+ " .. d.inst end
  text(19, 7, name, 12)
  local pulse = math.exp(-(now - (d.rep_t or 0)) / 0.25)
  text(127, 7, "x" .. d.reps, 7 + 8 * pulse, "r")
  -- how far it is to the next stage, when it moves on by itself
  if d.progress then
    screen.level(2)
    screen.rect(0, 9, math.floor(128 * util.clamp(d.progress, 0, 1) + 0.5), 1)
    screen.fill()
  end
end

function V.play(d, now)
  -- the morphs: towards what the stage shows
  local tm = (d.stage >= 2) and 1 or 0
  local tc = (d.stage >= 3) and 1 or 0
  local td = (d.stage >= 4) and 1 or 0
  st.mm = st.mm + (tm - st.mm) * 0.14
  st.mc = st.mc + (tc - st.mc) * 0.14
  st.md = st.md + (td - st.md) * 0.14
  if math.abs(st.mm - tm) < 0.01 then st.mm = tm end
  if math.abs(st.mc - tc) < 0.01 then st.mc = tc end
  if math.abs(st.md - td) < 0.01 then st.md = td end
  local mm, mc, md = ease(st.mm), ease(st.mc), ease(st.md)
  local intro = d.intro            -- 0..1 while the phrase is revealed
  local reveal = intro and (X0 + intro * W) or 999

  header(d, now)
  -- the playhead
  if d.tau then
    local x = math.floor(xof(d, d.tau) + 0.5)
    screen.level(2)
    screen.rect(x, 11, 1, 53)
    screen.fill()
  end
  -- the bars
  for b = 0, d.bars - 1 do
    local x = math.floor(xof(d, b * d.L / d.bars) + 0.5)
    for y = 12, 54, 3 do px(x, y, (b == 0) and 3 or 2) end
  end
  -- the staff: it shows through as the phrase is repeated, then it is there
  local sl = math.max(mm * 3, (d.stage == 1) and math.min(2, (d.reps or 0) * 0.35) or 0)
  if sl > 0.3 then
    screen.level(lv(sl))
    for _, y in ipairs(STAFF) do
      screen.move(1, y + 0.5)
      screen.line(127, y + 0.5)
    end
    screen.stroke()
  end
  -- the outline of the phrase: the words, fading as it is repeated
  local wf = (1 - mm) * util.clamp(1 - (d.reps or 0) * 0.09, 0.3, 1)
  if wf > 0.02 then
    for c = 1, #d.cols do
      local col = d.cols[c]
      local x = X0 + c - 1
      if x <= reveal and col.e > 0.03 then
        local h = math.floor(col.e * 9 + 0.5)
        screen.level(lv((2 + 5 * col.e) * wf))
        screen.move(x + 0.5, 34 - h - 0.5)
        screen.line(x + 0.5, 34 + h + 0.5)
        screen.stroke()
      end
    end
  end
  -- the pitch as it was said: a dotted line, a ghost once there are notes
  for c = 1, #d.cols, 2 do
    local col = d.cols[c]
    local x = X0 + c - 1
    if col.p and x <= reveal then
      local y = 30 - (col.p - d.raw_c) * 1.6
      if y >= 12 and y <= 52 then px(x, y, (1 - mm) * 6 + mm * 2) end
    end
  end
  -- the syllables: dots at their pitch, then notes on the staff
  for i, s in ipairs(d.syl) do
    local x = s.x + (s.xn - s.x) * mm
    local yr = util.clamp(30 - (s.raw - d.raw_c) * 1.6, 12, 52)
    local ys = util.clamp(SC - (s.step - d.step_c) * 2, 7, 49)
    local y = yr + (ys - yr) * mm
    if s.x <= reveal then
      local age = s.lit and (now - s.lit) or 9
      local nage = s.nlit and (now - s.nlit) or 9
      local base = 7 + util.clamp((d.reps or 0) * 0.8, 0, 5) * (1 - mm)
      if intro then
        local pop = (reveal - s.x) / 8
        base = 7 + 8 * math.exp(-pop)
      end
      if mm < 0.5 then
        local r = 1.2 + (s.w or 0.5) * 1.2 + 1.5 * math.exp(-age / 0.12)
        dot(x, y, r, base + 8 * math.exp(-age / 0.2))
        if age < 0.35 then ring(x, y, r + 1 + age * 22, 8 * (1 - age / 0.35)) end
      else
        note_glyph(x, y, base + 8 * math.exp(-nage / 0.25))
      end
    end
  end
  -- the chords: stacked bars under the staff, their names under them
  if mc > 0.01 then
    for j, c in ipairs(d.chords) do
      local x0 = xof(d, c.tau)
      local x1 = x0 + c.dur / d.L * W - 3
      local cur = d.chord_j == j
      local l = (cur and 11 or 4) * mc
      local wdt = math.max(1, (x1 - x0) * mc)
      -- one bar a note, the stack lifted a little as its bass rises
      local base = 49 - math.floor(util.clamp(((c.notes[1] or d.chord_lo) - d.chord_lo) * 0.35, 0, 3) + 0.5)
      -- (a chord that runs past the picture's end goes on at its start)
      local xa, wd = math.floor(x0 + 1.5), math.floor(wdt + 0.5)
      local over = xa + wd - (X0 + W)
      screen.level(lv(l))
      for k = 1, #c.notes do
        local y = base - (k - 1) * 3
        if over > 0 then
          screen.rect(xa, y, wd - over, 2)
          screen.rect(X0, y, over, 2)
        else
          screen.rect(xa, y, wd, 2)
        end
      end
      screen.fill()
      local name, room = c.name, (over > 0) and math.max(wd - over, over) or wd
      if screen.text_extents(name) > room + 2 then name = c.short end
      local nx = xa
      if over > 0 and over > wd - over then nx = X0 end
      text(nx, 57, name, (cur and 12 or 4) * mc)
    end
  end
  -- the rhythm, along the bottom
  if md > 0.01 then
    for _, dr in ipairs(d.drums) do
      local x = math.floor(xof(d, dr.tau) + 0.5)
      local age = dr.lit and (now - dr.lit) or 9
      local l = (3 + 4 * dr.vel + 9 * math.exp(-age / 0.1)) * md
      screen.level(lv(l))
      if dr.v == 0 then screen.rect(x - 1, 60, 3, 3)
      elseif dr.v == 1 then screen.rect(x, 59, 1, 5)
      elseif dr.v == 2 then screen.rect(x, 60, 2, 2)
      else screen.rect(x, 62, 1, 1) end
      screen.fill()
    end
  end
  -- what to do next
  if d.hint then text(64, 63, d.hint, 4, "c") end
end

-- the details, while K1 is held
function V.details(d)
  screen.level(0)
  screen.rect(6, 11, 116, 46)
  screen.fill()
  screen.level(6)
  screen.rect(6.5, 11.5, 115, 45)
  screen.stroke()
  for i, l in ipairs(d.lines) do text(12, 20 + (i - 1) * 8, l, (i == 1) and 15 or 9) end
end

-- a message: a band along the bottom, over the hints, never over the phrase
function V.message(s)
  screen.level(0)
  screen.rect(0, 52, 128, 12)
  screen.fill()
  screen.level(4)
  screen.move(0, 52.5)
  screen.line(128, 52.5)
  screen.stroke()
  text(64, 61, s, 15, "c")
end

function V.draw(d, now)
  screen.clear()
  screen.font_face(1)
  screen.font_size(8)
  screen.line_width(1)
  if d.play then V.play(d.play, now) else V.listen(d.listen, now) end
  if d.details then V.details(d.details) end
  if d.msg and not d.details then V.message(d.msg) end
  screen.update()
end

return V
