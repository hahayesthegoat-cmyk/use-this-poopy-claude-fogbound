extends Control
## DbD-style skill check: a needle sweeps the circle; press Space in the white zone (gold part = great).

var active := false
var angle := 0.0
var zone := 0.0
var width := 0.75
const SPEED := TAU / 1.1

func start() -> void:
	active = true
	angle = 0.0
	zone = randf_range(1.6, 4.8)
	visible = true
	queue_redraw()

func stop() -> void:
	active = false
	visible = false

## Returns "great", "good" or "miss".
func judge() -> String:
	if angle >= zone and angle <= zone + width * 0.25:
		return "great"
	if angle >= zone and angle <= zone + width:
		return "good"
	return "miss"

func _process(dt: float) -> void:
	if active:
		angle += SPEED * dt
		queue_redraw()

func _draw() -> void:
	var c := size / 2.0
	var r := 60.0
	draw_arc(c, r, 0, TAU, 64, Color(1, 1, 1, 0.25), 8)
	var a0 := zone - PI / 2
	draw_arc(c, r, a0, a0 + width, 24, Color.WHITE, 8)
	draw_arc(c, r, a0, a0 + width * 0.25, 12, Color(1, 0.83, 0.35), 8)
	var n := angle - PI / 2
	draw_line(c, c + Vector2(cos(n), sin(n)) * 70.0, Color(0.88, 0.13, 0.16), 4)
	draw_string(ThemeDB.fallback_font, c + Vector2(-26, 7), "SPACE", HORIZONTAL_ALIGNMENT_LEFT, -1, 18)
