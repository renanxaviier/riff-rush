class_name StarIcon
extends Control
## Estrela desenhada em código (não depende de fonte com o caractere ★).

var filled := true
var color := Color("#F2B53A")


func _init() -> void:
	custom_minimum_size = Vector2(72, 72)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var c := size / 2.0
	var r_out := minf(size.x, size.y) * 0.48
	var r_in := r_out * 0.45
	var pts := PackedVector2Array()
	for i in 10:
		var ang := -PI / 2.0 + i * PI / 5.0
		var r := r_out if i % 2 == 0 else r_in
		pts.append(c + Vector2(cos(ang), sin(ang)) * r)
	if filled:
		draw_colored_polygon(pts, color)
	else:
		draw_colored_polygon(pts, Color(1, 1, 1, 0.08))
	pts.append(pts[0])
	draw_polyline(pts, color if filled else Color(1, 1, 1, 0.3), 3.0, true)
