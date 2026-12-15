class_name StarIcon
extends Control
## Estrela com a arte do jogo (art/hud/estrela_*.png).

var filled := true
var special := false  # brilho extra (5 estrelas)
var color := Color("#F2B53A")  # mantido por compatibilidade


func _init() -> void:
	custom_minimum_size = Vector2(72, 72)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var name := "estrela_especial" if (filled and special) else ("estrela_cheia" if filled else "estrela_vazia")
	var tex: Texture2D = Global.tex("res://art/hud/%s.png" % name)
	if tex == null:
		return
	var side := minf(size.x, size.y)
	var k := side / 110.0  # a estrela comum tem ~110 px na arte
	var ts := tex.get_size() * k
	draw_texture_rect(tex, Rect2((size - ts) / 2.0, ts), false)
