class_name ChartNote
extends RefCounted
## Uma nota da pista.

var time: float = 0.0       ## segundo em que a nota chega na linha de acerto
var end_time: float = 0.0   ## fim da nota longa (igual a time se for nota curta)
var lane: int = 0           ## 0..4 = verde, vermelho, amarelo, azul, laranja; 5 = nota aberta
var hit := false
var missed := false
var holding := false        ## nota longa sendo segurada agora
var phrase := -1            ## índice da frase de especial (-1 = nota comum)
var kind := 0               ## 0 = palhetada, 1 = HOPO, 2 = tap


func is_sustain() -> bool:
	return end_time > time


func is_hopo_or_tap() -> bool:
	return kind != 0
