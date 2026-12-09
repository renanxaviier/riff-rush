extends Control
## Fundo animado do menu: degradê, estrelas, pista em perspectiva com notas descendo no ritmo (120 BPM).

const BEAT := 0.5
var t := 0.0
var notes: Array[Vector2] = []   # x = pista (0..4), y = profundidade (1 = horizonte, 0 = linha)
var stars: Array[Vector3] = []
var rng := RandomNumberGenerator.new()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	for i in 12:
		notes.append(Vector2(rng.randi_range(0, 4), rng.randf()))
	for i in 60:
		stars.append(Vector3(rng.randf(), rng.randf(), rng.randf_range(0.2, 1.0)))


func _process(delta: float) -> void:
	t += delta
	for i in notes.size():
		var n := notes[i]
		n.y -= delta * 0.4
		if n.y < -0.1:
			n = Vector2(rng.randi_range(0, 4), 1.0 + rng.randf() * 0.4)
		notes[i] = n
	queue_redraw()


func _persp(z: float) -> float:
	return 1.0 / (1.0 + 2.2 * z)


func _draw() -> void:
	var vp := size
	var pulse := exp(-fmod(t, BEAT) * 6.0)
	var top := Color("#1b1033").lerp(Color("#2a1650"), pulse * 0.3)
	var bottom := Color("#07050d")
	draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(vp.x, 0), vp, Vector2(0, vp.y)]),
		PackedColorArray([top, top, bottom, bottom]))

	for s in stars:
		var y := fposmod(s.y + t * 0.03 * s.z, 1.0) * vp.y
		draw_circle(Vector2(s.x * vp.x, y), 1.0 + 2.0 * s.z, Color(1, 1, 1, 0.08 + 0.25 * s.z))

	# pista em perspectiva na metade de baixo
	var horizon := vp.y * 0.42
	var line_y := vp.y * 1.02
	var lw := vp.x * 0.22
	var s_min := _persp(1.0)
	var to_pt := func(lane: float, z: float) -> Vector2:
		var s := _persp(z)
		var y := lerpf(horizon, line_y, (s - s_min) / (1.0 - s_min))
		return Vector2(vp.x * 0.5 + (lane - 2.0) * lw * s, y)
	var a: Vector2 = to_pt.call(-0.5, 1.0)
	var b: Vector2 = to_pt.call(4.5, 1.0)
	var c: Vector2 = to_pt.call(4.5, 0.0)
	var d: Vector2 = to_pt.call(-0.5, 0.0)
	var dim := Color(0.12, 0.08, 0.22, 0.0)
	var lit := Color(0.2, 0.13, 0.36, 0.55)
	draw_polygon(PackedVector2Array([a, b, c, d]), PackedColorArray([dim, dim, lit, lit]))
	draw_line(a, d, Color(0.54, 0.36, 1.0, 0.25 + 0.35 * pulse), 4.0, true)
	draw_line(b, c, Color(0.54, 0.36, 1.0, 0.25 + 0.35 * pulse), 4.0, true)
	for n in notes:
		if n.y > 1.0 or n.y < 0.0:
			continue
		var p: Vector2 = to_pt.call(n.x, n.y)
		var col: Color = Global.LANE_COLORS[int(n.x)]
		var fade := clampf((1.0 - n.y) / 0.2, 0.0, 1.0) * 0.6
		var r := lw * 0.3 * _persp(n.y)
		draw_set_transform(p, 0.0, Vector2(1.0, 0.55))
		draw_circle(Vector2.ZERO, r * 1.6, Color(col, fade * 0.15))
		draw_circle(Vector2.ZERO, r, Color(col, fade))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
