// Menu mockups and prototype for Full Throttle Flux.
// draw(name, state, values) returns one 1920x1080 screen as HTML. The prototype and every
// still picture in the document use it, so they cannot drift apart.
const U = n => `calc(var(--u)*${n})`;
const box = (x, y, w, h) => `left:${U(x)};top:${U(y)};width:${U(w)};` + (h ? `height:${U(h)};` : '');
const TRACKS = [
  { n: 'Utopia', img: 't3', k: '3', km: '6.0 km', lap: 50.914 },
  { n: 'Swoopy', img: 't5', k: '5', km: '8.3 km', lap: 71.382 },
  { n: 'Hairpin Alley', img: 't6', k: '6', km: '7.0 km', lap: 60.127 },
  { n: 'The Drop', img: 't7', k: '7', km: '7.1 km', lap: 61.640 }];
const SHIPS = [
  { n: 'Kestrel', img: 'ship1', d: 'A balanced ship suitable for all tracks.', s: [432, 65, 4] },
  { n: 'Tiburon', img: 'ship2', d: 'A fast ship suitable for all tracks.', s: [511, 90, 6] }];
const PATHS = {"3": "M229 232L219 232L209 232L199 232L189 232L179 233L169 233L159 235L150 238L141 243L133 248L125 254L116 259L108 264L99 269L90 272L80 275L70 276L61 277L51 277L41 275L32 271L23 266L16 259L11 251L10 241L12 232L16 223L20 214L25 205L28 196L29 186L27 176L28 166L34 158L34 148L32 138L38 130L39 120L35 111L31 102L25 94L20 86L15 77L14 67L19 59L28 55L38 56L47 58L57 60L67 60L77 58L86 55L96 53L106 54L115 58L123 64L129 72L132 81L132 91L134 101L141 107L151 107L157 100L156 90L152 81L150 71L148 61L151 52L158 45L168 43L177 45L186 50L191 58L193 68L196 78L203 84L208 93L205 102L199 110L192 117L186 125L181 134L180 144L185 152L192 159L200 164L209 168L219 170L229 171L238 167L247 162L254 155L259 147L260 137L254 129L246 127L236 130L231 138L231 147L237 155L246 159L256 163L265 166L274 170L282 176L289 183L296 190L301 199L306 208L309 217L310 227L306 236L297 237L288 233L278 231L268 233L259 232L249 231L239 231Z", "5": "M206 165L192 165L180 168L169 175L162 186L162 199L166 211L167 224L165 237L162 250L158 262L152 274L143 283L131 288L119 286L109 277L104 266L102 252L104 240L111 229L121 221L127 209L131 196L139 186L148 176L156 166L158 154L155 141L158 129L165 118L169 107L165 96L153 93L142 99L137 112L137 125L134 138L129 150L123 161L114 171L104 179L91 183L78 183L65 180L53 176L41 171L30 163L21 154L15 142L11 130L10 118L12 105L22 98L31 106L35 119L41 130L50 140L62 146L75 147L88 144L99 137L107 127L112 115L115 102L113 89L106 79L93 79L86 89L83 101L79 113L68 119L57 112L52 101L47 88L45 76L46 63L51 51L61 42L73 36L85 32L98 33L109 41L114 53L117 65L127 73L140 74L152 71L164 66L176 62L189 64L197 74L194 86L204 93L217 93L230 94L243 95L256 97L269 100L282 104L293 110L303 118L309 129L310 142L306 155L296 161L284 156L276 145L268 135L258 127L246 124L233 124L231 135L241 144L252 150L262 158L263 171L254 179L241 181L228 177L218 169Z", "6": "M197 242L185 243L174 244L162 246L150 248L139 251L127 253L115 254L103 255L91 256L80 257L68 257L56 257L44 255L33 252L22 247L12 240L10 229L20 223L31 221L43 222L55 224L67 224L79 222L90 221L97 212L90 204L78 202L69 195L67 183L75 176L86 173L98 172L110 172L122 175L133 179L144 183L155 188L166 193L177 197L189 200L200 200L211 194L214 184L206 175L196 169L185 164L174 159L163 155L151 154L139 154L127 155L116 155L104 154L92 154L80 154L69 149L62 139L61 128L63 116L72 110L84 110L96 109L107 105L114 96L109 86L104 76L113 69L124 65L136 63L148 63L159 64L171 68L181 73L189 82L193 93L193 104L183 110L172 112L160 114L149 111L138 112L126 115L115 120L106 126L106 137L118 137L129 136L141 134L153 131L164 129L176 127L188 126L199 125L211 126L221 132L226 143L227 154L226 166L227 178L230 189L239 197L250 199L261 195L271 189L283 186L294 189L303 197L308 207L310 219L308 231L302 241L292 246L280 248L268 248L256 247L245 246L233 245L221 244L209 243Z", "7": "M107 46L96 46L85 46L74 47L63 47L52 48L41 49L30 51L20 56L19 66L28 73L37 78L42 88L42 99L39 109L34 119L27 127L22 136L17 146L15 156L14 166L13 175L12 183L11 190L11 197L10 205L10 214L10 223L10 233L10 243L10 254L11 264L13 275L18 285L27 286L36 280L44 274L52 267L59 260L66 252L75 246L84 241L95 238L105 238L117 238L128 240L139 240L150 239L159 234L166 226L171 217L174 207L172 196L167 187L160 179L152 171L145 163L137 155L129 148L121 140L113 133L105 125L97 118L88 112L78 107L68 104L63 95L68 85L78 87L87 94L94 102L103 109L112 115L122 121L131 126L141 131L150 137L159 144L165 153L172 162L179 170L189 175L200 175L210 171L219 165L228 159L237 152L244 143L246 133L244 122L244 111L249 102L259 97L270 96L281 96L292 96L303 95L310 89L305 80L295 76L286 72L279 64L276 54L274 43L268 34L257 35L251 43L245 53L236 58L225 56L215 53L204 49L194 45L184 42L173 42L162 44L151 46L140 47L129 47L118 46Z"};
const ABC = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

/* ---- Values and options ---- */
const OFFON = ['Off', 'On'];
const O = {
  ship: SHIPS.map(s => s.n), track: TRACKS.map(t => t.n), diff: ['Easy', 'Medium', 'Hard'], laps: ['3 laps', 'Endless'],
  hud: ['Standard', 'Minimal', 'Off'], gfx: ['Low', 'Standard', 'High', 'Custom'], assist: ['Off', 'Low', 'Medium', 'Strong'], subs: OFFON,
  mode: ['Full screen', 'Windowed'], mon: ['1', '2'], res: ['Match screen', '1440 lines', '1080 lines', '900 lines'], fps: ['No limit', '144', '120', '60', '30'], vs: ['Off', 'On', 'Adaptive'], hdr: OFFON,
  white: ['Automatic', '100 nits', '150 nits', '200 nits', '250 nits', '300 nits'], peak: ['Automatic', '400 nits', '600 nits', '800 nits', '1000 nits', '1500 nits', '2000 nits'],
  aa: ['Off', 'MSAA 2x + SMAA', 'MSAA 4x + SMAA', 'TAA', 'FSR 2'], shad: ['Low', 'High', 'Ultra'], fx: ['Off', 'Low', 'Medium', 'High'], road: ['Low', 'High'], blur: OFFON,
  out: ['System default', 'Headphones'], range: ['Full', 'Reduced', 'Night'], mono: OFFON, bgm: OFFON, now: OFFON,
  size: ['100%', '125%', '150%', '200%'], look: ['Light', 'Dark'], flash: ['Full', 'Reduced'], thr: ['Hold', 'Toggle', 'Automatic'], anim: OFFON, flip: OFFON,
  dev: ['Keyboard', 'Controller', 'Wheel'], btime: ['Best lap', '3-lap total'], bmode: ['Time trial', 'Easy race', 'Medium race', 'Hard race'], bship: ['All ships', ...SHIPS.map(s => s.n)], bas: OFFON, bwho: ['This PC', 'Friends', 'Around me', 'Everyone'], dbg: OFFON
};
const DBG = ['Frame rate', 'Speed', 'Hover', 'Track', 'Handling', 'Input', 'Visuals', 'Orientation', 'Position', 'Respawn', 'Weather'];
DBG.forEach((d, i) => O['dbg' + i] = OFFON);
// What each preset sets: [Low, Standard, High], as indexes into O.
const PRE = { res: [3, 2, 0], aa: [1, 2, 2], shad: [0, 1, 2], fx: [1, 3, 3], road: [0, 1, 1], blur: [0, 1, 1] };
const V0 = () => ({
  ship: 0, track: 0, diff: 1, laps: 0, hud: 0, gfx: 1, assist: 0, subs: 1, music: 80, sfx: 80, mode: 0, mon: 0, res: 2, fps: 0, vs: 1, hdr: 1, white: 0, peak: 0, bright: 50, aa: 2, shad: 1, fx: 3, road: 1, blur: 1,
  master: 100, eng: 80, ui: 70, out: 0, range: 0, mono: 0, bgm: 1, now: 1, size: 0, look: 0, shake: 100, flash: 0, thr: 0, anim: 1, flip: 0, dev: 0, bmode: 0, btime: 0, bship: 0, bas: 0, bwho: 0, dz: 15, trg: 5,
  dbg: 0, ...Object.fromEntries(DBG.map((d, i) => ['dbg' + i, i < 2 ? 1 : 0])), ini: [2, 9, 18], mode2: 'race',
  keys: [
    [['W', ''], ['S', ''], ['A', 'Left'], ['D', 'Right'], ['Q', ''], ['E', ''], ['Up', ''], ['Down', ''], ['Esc', 'P'], ['R', '']],
    [['A', ''], ['B', ''], ['L stick left', ''], ['L stick right', ''], ['LT', ''], ['RT', ''], ['L stick up', ''], ['L stick down', ''], ['Menu', ''], ['View', '']],
    [['Right pedal', ''], ['Left pedal', ''], ['Wheel left', ''], ['Wheel right', ''], ['Left paddle', ''], ['Right paddle', ''], ['Button 5', ''], ['Button 6', ''], ['Button 9', ''], ['Button 8', '']]]
});
const ACT = ['Accelerate', 'Brake', 'Steer left', 'Steer right', 'Airbrake left', 'Airbrake right', 'Pitch up', 'Pitch down', 'Pause', 'Quick restart'];

/* ---- What is on each screen ---- */
const go = (l, to, help, g) => ({ l, t: 'go', to, help, g });
const opt = (l, id, help, g) => ({ l, t: 'opt', id, help, g });
const sl = (l, id, help, g) => ({ l, t: 'sl', id, help, g });
const act = (l, a, help, g) => ({ l, t: 'act', a, help, g });
const L = {
  main: () => [act('Race', 'race'), act('Time trial', 'tt'), go('Leaderboards', 'boards'), go('Settings', 'settings'), { ...act('Send race data', 'send'), tag: 'Test builds' }, act('Quit', 'quit')],
  ship: () => [{ ...opt('Ship', 'ship'), to: 'track' }],
  track: v => [{ ...opt('Track', 'track'), to: 'race' }, { ...(v.mode2 === 'tt' ? opt('Laps', 'laps') : opt('Difficulty', 'diff')), to: 'race' }],
  settings: () => [
    opt('Difficulty', 'diff', 'How fast the other ships are. You can also change this on the track screen.', 'Game'),
    opt('HUD', 'hud', 'How much is on screen while you race.'),
    opt('Quality', 'gfx', 'Low is for older PCs. Standard is the look the game is tuned for. High adds sharper shadows and full resolution. Changing anything on the advanced page turns this to Custom.', 'Graphics'),
    go('Advanced graphics', 'graphics', 'Resolution, anti-aliasing, shadows, effects and display options.'),
    sl('Music', 'music', 'Menu and race music.', 'Sound'),
    sl('Sound effects', 'sfx', 'Ships, impacts, boosts and menu sounds.'),
    go('Advanced sound', 'sound', 'Separate engine volume, output device, night mode, mono and the music list.'),
    { l: 'Driving assist', t: 'off', tag: 'Coming later', g: 'Accessibility', help: 'Will steer you away from walls. Planned for a later version of the game.' },
    opt('Subtitles', 'subs', 'Shows speech and important race sounds as text, such as “Final lap” and “Wrong way”.'),
    go('More accessibility', 'access', 'Text size, menu colours, camera shake, flashing effects, and hold or toggle for the throttle.'),
    go('Change controls', 'controls', 'Change any control on any device.', 'Controls'),
    go('Reset', 'reset', 'Choose what to reset: settings, controls or records. Nothing is erased until you confirm.', ' ')],
  graphics: () => [
    opt('Display mode', 'mode', 'Full screen always uses your screen’s own resolution and shape.', 'Display'),
    opt('Screen', 'mon', 'Which monitor to use.'),
    opt('3D resolution', 'res', 'How sharp the race itself is drawn. Menus and the HUD stay at full sharpness. Lower this first if the game runs slowly.'),
    opt('Frame rate limit', 'fps', 'Stops the game drawing more frames than you need. Lower limits mean less heat and noise.'),
    opt('VSync', 'vs', 'Stops the picture tearing. Turn it off for the quickest response.'),
    opt('HDR', 'hdr', 'Brighter lights and richer colour on screens that support it. It switches itself off on screens that don’t, so you can leave it on.'),
    go('Brightness setup', 'picture', 'Match the game to your screen with a test picture.'),
    opt('Anti-aliasing', 'aa', 'Smooths jagged edges. MSAA is the clearest at speed. TAA and FSR 2 are softer.', 'Quality'),
    opt('Shadows', 'shad', 'How sharp shadows are.'),
    opt('Effects', 'fx', 'Dust, spray, trails and impact sparks. Particle counts change from the next race.'),
    opt('Road detail', 'road', 'Panels, wear and markings on the road.'),
    opt('Motion blur', 'blur', 'Blurs fast movement. Turn it off if it makes you feel unwell.'),
    act('Reset this page', 'rgfx', 'Puts the graphics settings back to Standard.')],
  // The two HDR rows only exist while HDR is running.
  picture: v => [
    sl('Brightness', 'bright', 'Adjust until the dark logo is only just visible.'),
    ...(v.hdr ? [opt('HDR white level', 'white', 'How bright menus and ordinary white areas are. Automatic follows your system’s own setting.'),
      opt('HDR peak brightness', 'peak', 'How bright the sun, engines and boosts can get. Raise it until the logo disappears into the white, then go back one step.')] : []),
    act('Reset this page', 'rpic', 'Puts everything here back to automatic.')],
  sound: () => [
    sl('Overall volume', 'master', 'Everything at once.', 'Volume'), sl('Music', 'music', 'Menu and race music.'), sl('Sound effects', 'sfx', 'Impacts, boosts and other race sounds.'),
    sl('Engine', 'eng', 'Your own engine, separate from the other effects.'), sl('Menu sounds', 'ui', 'Clicks and moves in the menus.'),
    opt('Speakers', 'out', 'Which speakers or headphones to use.', 'Output'), opt('Loudness range', 'range', 'Night makes quiet sounds louder and loud sounds quieter. Useful for small speakers and late evenings.'),
    opt('Mono', 'mono', 'Plays the same sound in both ears.'), opt('Mute in background', 'bgm', 'Silences the game when you switch to another window.'),
    go('Music list', null, 'Choose which songs can play. This page isn’t in the prototype.', 'Music'), opt('Show song name', 'now', 'Shows the title and artist when a new song starts.')],
  access: () => [
    opt('Text size', 'size', 'Applies to every menu, the HUD and subtitles. Long pages scroll.', 'Reading'), opt('Menu colours', 'look', 'Light or dark. Both meet the 4.5 to 1 contrast rule.'), opt('Subtitles', 'subs', 'Shows speech and important race sounds as text.'),
    sl('Camera shake', 'shake', 'How much the camera jolts when you hit something. 0 turns it off.', 'Motion'), opt('Motion blur', 'blur', 'Blurs fast movement.'), opt('Flashing effects', 'flash', 'Reduced softens boost flashes, lightning and sparks.'), opt('Moving menus', 'anim', 'Turns menu movement and moving backgrounds on or off.'),
    { l: 'Driving assist', t: 'off', tag: 'Coming later', g: 'Driving', help: 'Will steer you away from walls. Planned for a later version of the game.' }, opt('Accelerate', 'thr', 'Hold the button, press once to switch on and off, or let the game do it.')],
  reset: () => [act('Reset settings', 'rset', 'Everything except your controls and records.'), act('Reset controls', 'rctl', 'Puts every device back to its default controls.'), act('Erase records on this PC', 'rrec', 'Deletes all times saved on this PC. Online times are not touched.')],
  controls: () => [opt('Device', 'dev'), ...ACT.map((a, i) => ({ l: a, t: 'key', k: i })), go('Set up step by step', 'wizard'), go('Sticks, pedals and vibration', 'tune'), act('Reset this device', 'rctl')],
  tune: () => [
    sl('Steering dead zone', 'dz', 'How far you move before steering starts. Raise it if the ship drifts by itself.'), sl('Steering sensitivity', 'sens', 'Higher turns more for the same movement.'),
    sl('Pedal and trigger start', 'trg', 'How far you press before a pedal or trigger counts.'), sl('Vibration', 'vib', '0 turns vibration off.'), opt('Flip pitch', 'flip', 'Swaps nose up and nose down.')],
  boards: () => [opt('Track', 'track'), opt('Mode', 'bmode'), opt('Time', 'btime'), opt('Ship', 'bship'), opt('Assist', 'bas'), opt('Players', 'bwho'), act('Race this track', 'raceb')],
  pause: () => [act('Resume', 'resume'), act('Restart race', 'restart'), opt('Graphics', 'gfx'), opt('HUD', 'hud'), sl('Music', 'music'), sl('Sound effects', 'sfx'), go('Controls', 'controls'), { ...go('Debug', 'debug'), tag: 'Test builds' }, act('Quit to menu', 'quitrace')],
  debug: () => [opt('Debug display', 'dbg'), ...DBG.map((d, i) => opt(d, 'dbg' + i))],
  results: () => [act('Race again', 'restart'), act('Change track', 'tracks'), act('Quit to menu', 'tomenu')]
};
const TITLE = { settings: 'Settings', graphics: 'Advanced graphics', picture: 'Brightness setup', sound: 'Advanced sound', access: 'Accessibility', reset: 'Reset', tune: 'Tuning' };

/* t: 'off' = greyed out, does nothing */
/* ---- Drawing ---- */
const time = t => { const m = Math.floor(t / 60); return `${m}:${(t - m * 60).toFixed(3).padStart(6, '0')}`; };
const hd = (t, small = '') => `<div class="hd"><span class="big">${t}</span>${small ? `<small>${small}</small>` : ''}<span class="chk"></span></div>`;
const outline = (k, css, w) => `<svg viewBox="0 0 320 320" style="${css}"><path d="${PATHS[k]}" fill="none" stroke="currentColor" stroke-width="${w}" stroke-linejoin="round"/></svg>`;
const bg = n => `<img class="bg" src="img/${n}.jpg" alt="">`;
const shade = c => `<div style="position:absolute;inset:0;background:${c}"></div>`;
const bars = (list, css = '') => list.map(([l, a, w]) => `<div class="ax"><span>${l}</span><span class="bar" style="${css}"><i style="left:${a}%;width:${w}%;${css && w > 5 ? 'background:var(--pink)' : css ? 'background:var(--soft)' : ''}"></i></span></div>`).join('');

function row(it, i, s, v) {
  const f = i === s.f, g = s.groups ? `<span class="g">${it.g || ''}</span>` : '';
  let r = '';
  if (it.t === 'opt') r = `<span class="v"><i class="a" data-d="-1">‹</i><b>${O[it.id][v[it.id]]}</b><i class="a" data-d="1">›</i></span>`;
  if (it.t === 'sl') { const x = v[it.id] ?? 50; r = `<span class="v"><span class="bar"><i style="width:${x}%"></i></span><span class="n">${x}</span></span>`; }
  if (it.t === 'go') r = '<span class="a">›</span>';
  if (it.t === 'key') r = v.keys[v.dev][it.k].map((k, c) => `<span class="chip${f && c === (s.col || 0) ? ' c' : ''}" data-c="${c}">${k || '–'}</span>`).join('');
  return `<div class="row${it.t === 'off' ? ' off' : ''}${f ? ' f' : ''}${s.groups && it.g && i ? ' sep' : ''}" data-i="${i}">${g}<span class="l">${it.l}</span>${it.tag ? `<span class="tag">${it.tag}</span>` : ''}${r}</div>`;
}
const rows = (name, s, v, css = '') => `<div class="rows" style="${css}">${L[name](v).map((it, i) => row(it, i, s, v)).join('')}</div>`;
// Button names in the bottom right corner follow the device in use.
const KEY = { move: ['D-pad', 'Arrows'], ok: ['A', 'Enter'], no: ['B', 'Esc'], start: ['Menu', 'Esc'] };
const prompts = (s, list = [['move', 'Move'], ['ok', 'Select'], ['no', 'Back']]) => `<div class="pr">${list.map(([k, t]) => `<span><b>${(KEY[k] || [k, k])[s.kb ? 1 : 0]}</b>${t}</span>`).join('')}</div>`;

function hud(level, v, paused) {
  if (level === 2) return '';
  const at = (p, h, c = '') => `<div class="${c}" style="${p}">${h}</div>`;
  let h = at(`right:${U(60)};top:${U(40)};text-align:right;font-size:${U(38)}`, `<span class="big" style="font-size:${U(72)}">3</span> of 8${level ? '' : '<br>1:21.406'}`, 'pad')
    + at(`left:50%;transform:translateX(-50%);top:${U(40)};font-size:${U(38)}`, 'Lap 2 of 3', 'pad')
    + at(`left:0;right:0;bottom:${U(56)};text-align:center`, `<span class="big" style="font-size:${U(64)}">${SHIPS[v.ship].s[0] - 11}</span><br><span style="font-size:${U(28)}">km/h</span>`);
  if (level === 0) h += (paused ? '' : at(`left:${U(60)};top:${U(40)};font-size:${U(30)};line-height:1.5`, 'Lap 1 &nbsp;0:53.120<br>Best &nbsp;0:50.914', 'pad'))
    + at(`left:50%;bottom:${U(36)};transform:translateX(-50%);width:${U(420)}`, '<svg viewBox="0 0 420 210" style="display:block;width:100%"><path d="M20 200A190 190 0 0 1 400 200" fill="none" stroke="#ffffff55" stroke-width="12"/><path d="M20 200A190 190 0 0 1 338 60" fill="none" stroke="#fff" stroke-width="12"/></svg>');
  return `<div class="hud">${h}</div>`;
}

function helpBox(it, v, css) {
  if (!it || !it.help) return '';
  let x = '';
  const dl = a => `<dl>${a.map(([l, t]) => `<dt>${l}</dt><dd>${t}</dd>`).join('')}</dl>`;
  if (it.id === 'hud') x = `<div class="scr"><div class="in">${bg('t5')}${hud(v.hud, v)}</div></div>`;
  if (it.id === 'gfx') x = dl([['3D resolution', 'res'], ['Anti-aliasing', 'aa'], ['Shadows', 'shad'], ['Effects', 'fx'], ['Motion blur', 'blur']].map(([l, k]) => [l, O[k][v[k]]]));
  if (it.id === 'res') x = dl([['Your screen', '3440 × 1440'], ['Race drawn at', ['3440 × 1440', '3440 × 1440', '2580 × 1080', '2150 × 900'][v.res]]]);
  if (it.id === 'hdr') x = dl([['Your screen', 'Supports HDR'], ['In use now', v.hdr ? 'HDR' : 'Standard']]);
  if (['bright', 'white', 'peak'].includes(it.id)) {
    const [b, o] = { bright: ['#000', .06 + v.bright / 500], white: ['#d8d2dc', 1], peak: ['#fff', .16] }[it.id];
    x = `<div style="background:${b};padding:${U(70)} ${U(50)};border-radius:0 ${U(22)} ${U(22)}"><img src="img/logo.svg" alt="" style="display:block;width:100%;opacity:${o}${it.id === 'white' ? '' : ';filter:grayscale(1)'}"></div>`;
  }
  return `<div class="help" style="${css}"><h5>${it.l}</h5><p>${it.help}</p>${x}</div>`;
}
function listPage(name, s, v, rh, groups, crumb = '') {
  const items = L[name](v), h = items.length * rh + 144, y = (980 - h) / 2;
  return `${bg(s.from === 'pause' ? 'pause' : 'main')}${shade('#1b142066')}<div class="plate" style="${box(60, y, 1230, h)};--rh:${rh}">${hd(TITLE[name], crumb)}${rows(name, { ...s, groups }, v)}</div>${helpBox(items[s.f], v, box(1330, y, 530))}${prompts(s)}`;
}

const NAMES = [
  ['CJS', 'NVA', 'RKT', 'CJS', 'MIA', 'LEO', 'CJS', 'OTO', 'ZED', 'BEX'],
  ['nine_lives', 'Voltfinch', 'You', 'halfpipe', 'Mags', 'tenlaps', 'Orla', 'driftwood', 'Pim', 'kettle'],
  ['redline77', 'softwall', 'Ines', 'You', 'Quill', 'overbank', 'jetsam', 'Tomo', 'lowpass', 'Arc'],
  ['vantablade', 'Sable', 'hexdrive', 'Mirao', 'OneMoreLap', 'zenith', 'Kuro', 'apexseal', 'Lumen', 'fathom']];
function board(v) {
  const who = v.bwho, me = [0, 2, 3, -1][who], k = v.btime ? 3.09 : 1;
  const base = (TRACKS[v.track].lap + (v.bship === 1 ? 4.2 : 0) + (v.bas ? 2.1 : 0) - (v.bmode ? .7 : 0) - [0, .6, .35, 3.1][who]) * k;
  return NAMES[who].map((n, i) => ({ r: (who === 2 ? 1204 : 1) + i, n, me: i === me, s: v.bship ? SHIPS[v.bship - 1].n : (i * 7 + 3) % 4 ? 'Tiburon' : 'Kestrel', t: base + (i * .231 + i * i * .034) * k }));
}

const SCREEN = {
  intro: s => `${shade('#e92067')}<img src="img/logo.svg" alt="" style="position:absolute;${box(460, 380, 1000)}">${prompts(s, [[s.kb ? 'Any key' : 'Any button', 'Skip']])}`,
  main: (s, v) => `<img class="bg" src="img/main.jpg" alt="" style="width:120%;height:120%;top:-10%"><img src="img/logo.svg" alt="" style="position:absolute;${box(60, 56, 760)}">
    <div class="plate main" style="${box(60, 280, 760, 594)};--rh:92">${rows('main', s, v)}</div>
    <div style="position:absolute;left:${U(60)};bottom:${U(30)};font-size:${U(27)};background:#1b1420e6;padding:${U(10)} ${U(22)};border-radius:0 ${U(20)} ${U(20)}">Now playing: Shift Intensity</div>${prompts(s, [['move', 'Move'], ['ok', 'Select']])}`,
  ship: (s, v) => {
    const S = SHIPS[v.ship];
    return `${shade('var(--stage)')}<div class="big" style="position:absolute;left:${U(60)};top:${U(72)};font-size:${U(104)};white-space:nowrap;color:var(--ink)">${S.n}</div>
    <img src="img/${S.img}.webp" alt="" style="position:absolute;${box(715, 255, 1170)}">
    <div class="plate" style="${box(60, 270, 640, 470)};--rh:76;--vw:400"><div style="background:var(--tint)">${rows('ship', s, v, `padding:${U(14)}`)}</div>
    <div style="padding:${U(26)} ${U(36)}"><p style="margin:0 0 ${U(20)};line-height:1.4">${S.d}</p>${[['Top speed', S.s[0] / 560, S.s[0] + ' km/h'], ['Thrust', S.s[1] / 100, S.s[1]], ['Grip', S.s[2] / 7, S.s[2]]].map(([l, p, t]) => `<div class="st"><span>${l}</span><span class="bar"><i style="width:${p * 100}%"></i></span><b>${t}</b></div>`).join('')}
    <div style="color:var(--soft);margin-top:${U(22)};font-size:${U(28)}">Ship ${v.ship + 1} of ${SHIPS.length}, by Flux Industries</div></div></div>${prompts(s, [['move', 'Change ship'], ['ok', 'Choose track'], ['no', 'Back']])}`;
  },
  track: (s, v) => {
    const T = TRACKS[v.track], fact = (l, t) => `<span style="color:var(--soft);font-size:${U(28)}">${l}</span><br><b>${t}</b><br>`;
    return `${bg(T.img)}<div class="big" style="position:absolute;left:${U(60)};top:${U(72)};font-size:${U(104)};white-space:nowrap;text-shadow:0 0 ${U(26)} #000,0 0 ${U(60)} #000a">${T.n}</div>
    <div class="plate" style="${box(60, 270, 640, 520)};--rh:72;--vw:360"><div style="background:var(--tint)">${rows('track', s, v, `padding:${U(14)}`)}</div>
    <div style="padding:${U(24)} ${U(36)};display:grid;grid-template-columns:${U(300)} 1fr;gap:${U(26)};align-items:center">${outline(T.k, 'width:100%', 9)}<div style="line-height:1.35">${fact('Length', T.km)}${fact('Your best lap', time(T.lap))}${fact('Ship', SHIPS[v.ship].n)}</div></div></div>${prompts(s, [['move', 'Change'], ['ok', 'Start race'], ['no', 'Back']])}`;
  },
  settings: (s, v) => listPage('settings', s, v, 62, 1),
  graphics: (s, v) => listPage('graphics', s, v, 58, 1, 'in Settings'),
  picture: (s, v) => listPage('picture', s, v, 78, 0, 'in Graphics'),
  sound: (s, v) => listPage('sound', s, v, 66, 1, 'in Settings'),
  access: (s, v) => listPage('access', s, v, 72, 1, 'in Settings'),
  reset: (s, v) => listPage('reset', s, v, 78, 0, 'in Settings'),
  tune: (s, v) => listPage('tune', s, v, 78, 0, 'in Controls'),
  controls: (s, v) => `${bg(s.from === 'pause' ? 'pause' : 'main')}${shade('#1b142066')}<div class="plate" style="${box(60, 40, 1190, 896)};--rh:54;--vw:400">${hd('Controls')}${rows('controls', s, v)}</div>
    <div class="help" style="${box(1290, 40, 570)}"><h5>Try it</h5><p>Move your controls. The bars show what the game receives.</p>${bars([['Steer', 50, 26], ['Accelerate', 0, 88], ['Brake', 0, 0], ['Airbrake left', 0, 0], ['Airbrake right', 0, 42], ['Pitch', 50, 0]])}
    <p style="margin:${U(26)} 0 0">${s.kb ? 'Arrows, Enter and Esc' : 'D-pad, A and B'} always work in menus, so you can’t lock yourself out.</p></div>${prompts(s, [['move', 'Move'], ['ok', 'Change control'], ['no', 'Back']])}`,
  wizard: s => `${bg('main')}${shade('#1b142099')}<div class="plate" style="${box(360, 130, 1200, 700)}">${hd('Step 3 of 10')}<div style="padding:${U(36)} ${U(48)}"><div class="big" style="font-size:${U(64)}">Steer left</div>
    <p style="font-size:${U(34)};margin:${U(22)} 0 ${U(28)};line-height:1.45">Move or press whatever you want to use, then let go. Any wheel, pedal, stick, switch or button works.</p>
    <div style="color:var(--soft);font-size:${U(28)};margin-bottom:${U(8)}">What your USB wheel is sending</div>${bars([['Axis 0', 12, 38], ['Axis 1', 0, 2], ['Axis 2', 0, 2]], 'background:var(--track)')}
    <div style="display:flex;gap:${U(16)};margin-top:${U(28)};--rh:66"><div class="row f">Skip this one</div><div class="row" style="background:var(--tint)">Go back a step</div></div></div></div>${prompts(s)}`,
  boards: (s, v) => {
    const T = TRACKS[v.track], R = board(v), i = R.findIndex(r => r.me), up = R[i - 1];
    const note = up ? `Next to beat: <b>${up.n}</b>, ${(R[i].t - up.t).toFixed(3)} s faster than you.` : i === 0 ? 'You hold the record here.' : 'You are <b>1,207th</b> of 8,412 players.';
    return `${bg(T.img)}${shade('#1b142080')}<div class="plate" style="${box(60, 80, 720, 850)};--rh:68;--vw:350"><div class="hd"><span class="big">Leaderboards</span></div>${rows('boards', s, v, 'flex:none')}<div style="display:grid;place-items:center;flex:1;min-height:0">${outline(T.k, `height:${U(230)}`, 8)}</div></div>
    <div class="plate" style="${box(820, 80, 1040, 850)}"><table><tr><th class="r" style="width:${U(110)}">Rank</th><th>Name</th><th>Ship</th><th class="r">Time</th><th class="r">Gap</th></tr>${R.map((r, j) => `<tr${r.me ? ' class="me"' : ''}><td class="r">${r.r}</td><td>${r.n}</td><td>${r.s}</td><td class="r">${time(r.t)}</td><td class="r">${j ? '+' + (r.t - R[0].t).toFixed(3) : ''}</td></tr>`).join('')}</table>
    <div style="margin-top:auto;padding:${U(24)} ${U(36)} ${U(30)};font-size:${U(32)};line-height:1.45">${note}<br><span style="color:var(--soft);font-size:${U(28)}">${v.bwho ? 'Online boards come later, with Steam.' : 'Saved on this PC.'}</span></div></div>${prompts(s)}`;
  },
  race: (s, v) => `${bg('pause')}${hud(v.hud, v)}${prompts(s, [['start', 'Pause'], ['ok', 'Finish (prototype only)']])}`,
  pause: (s, v) => `${bg('pause')}${hud(v.hud, v, 1)}<div class="plate" style="${box(60, 90, 700, 792)};--rh:72;--vw:330">${hd('Paused')}${rows('pause', s, v)}</div>${prompts(s, [['move', 'Move'], ['ok', 'Select'], ['no', 'Resume']])}`,
  debug: (s, v) => `${bg('pause')}<div class="plate" style="${box(60, 90, 700, 846)};--rh:58;--vw:250">${hd('Debug', 'Test builds')}${rows('debug', s, v)}</div>${v.dbg ? `<div class="help" style="${box(1400, 90, 460)};line-height:1.6">${DBG.map((d, i) => v['dbg' + i] ? `${d}: ${['60 fps', '421 km/h', '2.75 m', 'Banking', 'Grip 4.0', 'Throttle 100%', 'Roll 12°', 'Up 0, 1, 0', '212, 8, -90', 'Armed', 'Clear'][i]}<br>` : '').join('')}</div>` : ''}${prompts(s)}`,
  results: (s, v, initials) => {
    const cr = [['Cobalt', 158.204], ['Violet', 158.911], ['You', 159.342], ['Crimson', 160.077], ['Emerald', 161.530], ['Arctic', 162.018], ['Tangerine', 163.446], ['Magenta', 165.209]];
    const low = initials
      ? `<div style="background:var(--tint);margin:auto ${U(16)} ${U(16)};padding:${U(18)};border-radius:0 ${U(22)} ${U(22)} ${U(22)};text-align:center"><b style="font-size:${U(32)}">Fastest lap on this PC. Your initials?</b><div class="slots">${v.ini.map((c, i) => `<div class="slot${i === (s.slot || 0) ? ' f' : ''}" data-slot="${i}"><span data-l="1">▲</span><b>${ABC[c]}</b><span data-l="-1">▼</span></div>`).join('')}</div><span style="font-size:${U(27)}">Up and down change the letter. Or just type.</span></div>`
      : `<div style="margin-top:auto">${s.saved ? `<div style="padding:0 ${U(40)};font-size:${U(30)};color:var(--soft)">Fastest lap saved as ${v.ini.map(c => ABC[c]).join('')}.</div>` : ''}${rows('results', s, v)}</div>`;
    return `${bg('res')}<div class="plate" style="${box(60, 90, 760, 840)};--rh:76"><div class="hd" style="height:${U(170)}"><span class="big" style="font-size:${U(100)}">3rd</span><small style="font-size:${U(32)};line-height:1.35">${TRACKS[v.track].n}, ${O.diff[v.diff]}<br>${SHIPS[v.ship].n}</small></div>
    <div style="padding:${U(26)} ${U(40)} 0;display:grid;grid-template-columns:1fr auto;font-size:${U(32)};line-height:1.6"><b>Total</b><b>2:39.342</b><span>Lap 1</span><span>0:55.310</span><span>Lap 2</span><span>0:53.118</span><b>Lap 3, new best lap</b><b>0:50.914</b></div>${low}</div>
    <div class="plate" style="${box(1130, 90, 730, 458)}"><table>${cr.map(([n, t], i) => `<tr${n === 'You' ? ' class="me"' : ''}><td class="r" style="width:${U(80)}">${i + 1}</td><td>${n}</td><td class="r">${time(t)}</td><td class="r">${i ? '+' + (t - cr[0][1]).toFixed(3) : ''}</td></tr>`).join('')}</table></div>
    ${prompts(s, initials ? [['move', 'Letter'], ['ok', 'Save'], ['no', 'Skip']] : [['move', 'Move'], ['ok', 'Select']])}`;
  },
  initials: (s, v) => SCREEN.results(s, v, 1)
};
function draw(name, s, v) {
  const d = s.dlg;
  return `<div class="in">${SCREEN[name](s, v)}${d ? `<div class="dlg"><div class="plate">${hd(d.t)}<p>${d.p}</p>${d.b ? `<div class="bt">${d.b.map((b, i) => `<div class="row${i === d.f ? ' f' : ''}" data-b="${i}">${b[0]}</div>`).join('')}</div>` : ''}</div></div>` : ''}</div>`;
}

/* ---- Prototype ---- */
function prototype(el, onLook) {
  let v = V0(), stack = [{ n: 'main', f: 0, kb: 1 }], listen = null;
  const top = () => stack[stack.length - 1];
  const paint = () => { el.innerHTML = draw(top().n, top(), v); onLook(v.look); };
  const push = (n, x = {}) => stack.push({ n, f: 0, kb: 1, from: top().n === 'pause' ? 'pause' : top().from, ...x });
  const home = () => { stack = [{ n: 'main', f: 0, kb: 1 }]; };
  const ask = (t, p, b, f = 0) => { top().dlg = { t, p, b, f }; };
  const race = () => { home(); push('race'); };
  const setPreset = p => Object.keys(PRE).forEach(k => { v[k] = PRE[k][p]; });
  const back = () => {
    const s = top();
    if (s.dlg) { s.dlg = null; listen = null; }
    else if (s.n === 'race') push('pause');
    else if (s.n === 'initials') { s.n = 'results'; s.f = 0; }
    else if (s.n === 'results' || s.n === 'intro') home();
    else if (s.n === 'main') s.f = L.main(v).length - 1;
    else stack.pop();
  };
  const change = (it, d) => {
    if (it.t === 'sl') v[it.id] = Math.max(0, Math.min(100, (v[it.id] ?? 50) + d * 5));
    if (it.t === 'key') top().col = d > 0 ? 1 : 0;
    if (it.t !== 'opt') return;
    const n = O[it.id].length, c = v[it.id];
    if (it.id === 'gfx') { v.gfx = c === 3 ? (d > 0 ? 0 : 2) : (c + d + 3) % 3; setPreset(v.gfx); return; }
    v[it.id] = (c + d + n) % n;
    if (PRE[it.id]) { const m = [0, 1, 2].findIndex(p => Object.keys(PRE).every(k => v[k] === PRE[k][p])); v.gfx = m < 0 ? 3 : m; }
  };
  const A = {
    race() { v.mode2 = 'race'; push('ship'); }, tt() { v.mode2 = 'tt'; push('ship'); },
    send() { ask('Send race data', 'This saves your recorded laps as one file on your desktop. Please send that file to the developer.', [['Save file', back], ['Cancel', back]]); },
    quit() { ask('Quit', 'Leave the game?', [['Quit', back], ['Stay', back]], 1); },
    resume: back, restart: race, tomenu: home,
    quitrace() { ask('Quit to menu', 'You will lose this race.', [['Quit race', home], ['Keep racing', back]], 1); },
    tracks() { home(); push('ship'); push('track'); }, raceb() { v.mode2 = v.bmode ? 'race' : 'tt'; if (v.bmode) v.diff = v.bmode - 1; push('ship'); push('track'); },
    rgfx() { v.gfx = v.hdr = 1; setPreset(1); }, rpic() { v.bright = 50; v.white = v.peak = 0; },
    rset() { ask('Reset settings', 'Put all settings back to their defaults? Controls and records stay as they are.', [['Reset', () => { v = { ...V0(), keys: v.keys }; back(); }], ['Cancel', back]], 1); },
    rctl() { ask('Reset controls', 'Put the controls back to their defaults?', [['Reset', () => { v.keys = V0().keys; back(); }], ['Cancel', back]], 1); },
    rrec() { ask('Erase records', 'Delete every time saved on this PC? This cannot be undone.', [['Erase', back], ['Cancel', back]], 1); }
  };
  const enter = () => {
    const s = top();
    if (s.dlg) { if (s.dlg.b) s.dlg.b[s.dlg.f][1](); return; }
    if (s.n === 'intro') return home();
    if (s.n === 'race') { home(); return push('initials', { slot: 0 }); }
    if (s.n === 'initials') { s.n = 'results'; s.f = 0; s.saved = 1; return; }
    if (s.n === 'wizard') return back();
    const it = L[s.n](v)[s.f];
    if (it.t === 'act') return A[it.a]();
    if (it.to === 'race') return race();
    if (it.to) return push(it.to);
    if (it.t === 'opt') return change(it, 1);
    if (it.t === 'key') {
      if (v.dev) return ask('Controls', 'This prototype can only listen to a keyboard. Set Device to Keyboard to try it.', [['OK', back]]);
      listen = { k: it.k, c: s.col || 0 };
      ask(it.l, 'Press the key you want to use. In the game this closes by itself after 5 seconds if you do nothing.');
    }
  };
  const move = d => {
    const s = top();
    if (s.dlg) { if (s.dlg.b) s.dlg.f = (s.dlg.f + d + s.dlg.b.length) % s.dlg.b.length; }
    else if (s.n === 'initials') v.ini[s.slot] = (v.ini[s.slot] - d + ABC.length) % ABC.length;
    else if (L[s.n]) { const n = L[s.n](v).length; s.f = (s.f + d + n) % n; }
  };
  const side = d => {
    const s = top();
    if (s.dlg) move(d);
    else if (s.n === 'initials') s.slot = Math.max(0, Math.min(2, s.slot + d));
    else if (L[s.n]) change(L[s.n](v)[s.f], d);
  };
  const bind = name => {
    const { k, c } = listen, K = v.keys[0], old = K[k][c];
    listen = null; top().dlg = null;
    let hit = null;
    K.forEach((a, i) => a.forEach((x, j) => { if (x === name && !(i === k && j === c)) hit = [i, j]; }));
    if (!hit) { K[k][c] = name; return; }
    ask('Already in use', `${name} is used for ${ACT[hit[0]].toLowerCase()}.`, [['Swap them', () => { K[hit[0]][hit[1]] = old; K[k][c] = name; back(); }], ['Use for both', () => { K[k][c] = name; back(); }], ['Cancel', back]]);
  };
  const SHORT = { ArrowLeft: 'Left', ArrowRight: 'Right', ArrowUp: 'Up', ArrowDown: 'Down', ' ': 'Space', Escape: 'Esc' };
  el.addEventListener('keydown', e => {
    if (e.key === 'Tab' || e.ctrlKey || e.metaKey || e.altKey) return;
    const s = top();
    if (listen) { if (e.key === 'Shift' || !/^[\w ]+$|^.$/.test(e.key) || e.key === '<') return; e.preventDefault(); bind(SHORT[e.key] || (e.key.length === 1 ? e.key.toUpperCase() : e.key)); return paint(); }
    if (s.n === 'initials' && /^[a-z0-9]$/i.test(e.key)) { v.ini[s.slot] = ABC.indexOf(e.key.toUpperCase()); s.slot = Math.min(2, s.slot + 1); e.preventDefault(); return paint(); }
    if (s.n === 'intro') { e.preventDefault(); home(); return paint(); }
    const F = { ArrowUp: () => move(-1), ArrowDown: () => move(1), ArrowLeft: () => side(-1), ArrowRight: () => side(1), Enter: enter, ' ': enter, Escape: back, Backspace: back }[e.key];
    if (!F) return;
    e.preventDefault(); F(); paint();
  });
  el.addEventListener('mousemove', e => {
    const r = e.target.closest('.row'), s = top();
    if (!r) return;
    if (r.dataset.b !== undefined) { if (s.dlg.f !== +r.dataset.b) { s.dlg.f = +r.dataset.b; paint(); } }
    else if (!s.dlg && r.dataset.i !== undefined && s.f !== +r.dataset.i) { s.f = +r.dataset.i; paint(); }
  });
  el.addEventListener('click', e => {
    el.focus({ preventScroll: true });
    const s = top(), t = e.target, r = t.closest('.row'), slot = t.closest('.slot');
    if (s.n === 'intro') home();
    else if (slot) { s.slot = +slot.dataset.slot; if (t.dataset.l) move(-t.dataset.l); }
    else if (!r || (s.dlg && r.dataset.b === undefined)) return;
    else if (r.dataset.b !== undefined) { s.dlg.f = +r.dataset.b; enter(); }
    else if (s.n === 'wizard') back();
    else {
      s.f = +r.dataset.i;
      const it = L[s.n](v)[s.f], bar = t.closest('.bar');
      if (t.dataset.d) change(it, +t.dataset.d);
      else if (bar) { const q = bar.getBoundingClientRect(); v[it.id] = Math.round((e.clientX - q.left) / q.width * 20) * 5; }
      else { if (t.dataset.c) s.col = +t.dataset.c; enter(); }
    }
    paint();
  });
  paint();
  const run = f => () => { f(); paint(); el.focus({ preventScroll: true }); };
  return { back: run(back), intro: run(() => { stack = [{ n: 'intro', f: 0, kb: 1 }]; }), look(i) { v.look = i; paint(); } };
}
