class_name MenuStyle
## Colours, type and shapes of the menus. Everything comes from the logo: white
## plates, a thick pink border, one square corner top left and three round ones.
## Sizes are pixels on a 1920x1080 screen.

const PINK := Color("d9165b")      # menu pink: white text on it reaches 5 to 1
const LOGO_PINK := Color("e92067") # large areas without text
const DARK := Color("1b1420")
const BAR_ON_PINK := Color("8d0c3a")

const LIGHT_SET := {
	plate = Color.WHITE, ink = DARK, soft = Color("6a6070"), line = Color("e4dfe7"),
	tint = Color("fbe3ec"), track = Color("ddd6e1"), stage = Color("d9d0df"), accent = PINK,
}
const DARK_SET := {
	plate = Color("1f1725"), ink = Color.WHITE, soft = Color("bdb3c5"), line = Color("3a2f43"),
	tint = Color("4a1c33"), track = Color("4a3d55"), stage = Color("55465f"), accent = Color("ff5c93"),
}

const SAIRA := preload("res://fonts/saira/Saira-Variable.ttf")
const BARTLE := preload("res://fonts/bbh_bartle/BBHBartle-Regular.ttf")

static var _fonts := {}


## A colour by role: plate, ink, soft, line, tint, track, stage or accent.
## Follows the "Menu colours" setting.
static func colour(role: StringName) -> Color:
	return (DARK_SET if Settings.get_value("look/dark") else LIGHT_SET)[role]


## A text size as the "Text size" setting makes it. Small text grows all the
## way; what is large already stops at 60, so 200% still fits the screen.
static func px(size: int) -> int:
	return maxi(size, mini(roundi(size * text_scale()), 60))


static func text_scale() -> float:
	return Settings.get_value("look/text_size") / 100.0


## True when text is so large that lists take the whole width of the screen.
static func is_wide() -> bool:
	return text_scale() >= 1.5


## A plate's width, grown along with the text.
static func wide_px(width: float) -> float:
	return minf(width * text_scale(), 1800.0)


## Saira at a weight from 100 to 900, with digits of one width so that times
## and numbers don't jitter as they change.
static func font(weight := 500) -> Font:
	if not _fonts.has(weight):
		var ts := TextServerManager.get_primary_interface()
		var f := FontVariation.new()
		f.base_font = SAIRA
		f.variation_opentype = {ts.name_to_tag("wght"): weight}
		f.opentype_features = {ts.name_to_tag("tnum"): 1}
		_fonts[weight] = f
	return _fonts[weight]


## BBH Bartle, for titles only. Capitals only; missing letters come from Saira.
static func title_font() -> Font:
	if not _fonts.has("title"):
		var f := FontVariation.new()
		f.base_font = BARTLE
		f.fallbacks = [font(700)]
		_fonts["title"] = f
	return _fonts["title"]


## Stops a label growing past `size` pixels, where more would not fit.
static func cap(l: Label, size: int) -> Label:
	l.add_theme_font_size_override("font_size", mini(l.get_theme_font_size("font_size"), size))
	return l


static func label(text: String, size: int, weight := 500, colour_ := Color.WHITE) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font(weight))
	l.add_theme_font_size_override("font_size", px(size))
	l.add_theme_color_override("font_color", colour_)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func title(text: String, size: int, colour_ := Color.WHITE) -> Label:
	var l := label(text.to_upper(), size, 700, colour_)
	l.add_theme_font_override("font", title_font())
	# Titles are large already and the letters are wide: they keep their size.
	l.add_theme_font_size_override("font_size", size)
	return l


## Label that wraps inside its container.
static func paragraph(text: String, size: int, colour_ := Color.WHITE) -> Label:
	var l := label(text, size, 500, colour_)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## A filled shape with the logo's corners: square top left, `radius` elsewhere.
static func box(fill: Color, radius := 0, border := 0, border_colour := PINK) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	s.corner_radius_top_right = radius
	s.corner_radius_bottom_left = radius
	s.corner_radius_bottom_right = radius
	s.corner_detail = 12
	s.set_border_width_all(border)
	s.border_color = border_colour
	return s


static func pad(s: StyleBox, left: float, top: float, right: float, bottom: float) -> StyleBox:
	s.content_margin_left = left
	s.content_margin_top = top
	s.content_margin_right = right
	s.content_margin_bottom = bottom
	return s
