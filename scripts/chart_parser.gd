class_name ChartParser
extends RefCounted
## Lê arquivos .chart (formato do Clone Hero / Moonscraper).
## Suporta: [Song] (Resolution, Offset), [SyncTrack] (mudanças de BPM) e as
## seções [EasySingle] ... [ExpertSingle] (guitarra) com notas normais, abertas e longas,
## HOPO natural (até 1/12 = resolution/3 ticks, regra do Clone Hero), N 5 (inverte HOPO/strum),
## N 6 (tap), frases de especial (S 2) e marcadores de seção do [Events].

const DIFF_SECTIONS := {
	"Easy": "EasySingle",
	"Medium": "MediumSingle",
	"Hard": "HardSingle",
	"Expert": "ExpertSingle",
}

var resolution: float = 192.0
var offset: float = 0.0
var song_info: Dictionary = {}
var tempos: Array = []          ## [{tick, bpm, time}] em ordem
var sections: Dictionary = {}   ## nome da seção -> Array de linhas


func load_file(path: String) -> bool:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return false
	text = text.trim_prefix(String.chr(0xFEFF))  # remove BOM, se houver

	var current := ""
	for raw in text.split("\n"):
		var line: String = String(raw).strip_edges()
		if line.is_empty() or line == "{" or line == "}":
			continue
		if line.begins_with("[") and line.ends_with("]"):
			current = line.substr(1, line.length() - 2)
			var lines: Array = []
			sections[current] = lines
		elif current != "":
			(sections[current] as Array).append(line)

	for line in sections.get("Song", []):
		var kv := _split_kv(line)
		if kv.size() == 2:
			song_info[kv[0]] = kv[1]
	resolution = maxf(1.0, String(song_info.get("Resolution", "192")).to_float())
	offset = String(song_info.get("Offset", "0")).to_float()

	_build_tempo_map()
	return true


func _build_tempo_map() -> void:
	var raw: Array = []
	for line in sections.get("SyncTrack", []):
		var kv := _split_kv(line)
		if kv.size() != 2:
			continue
		var parts := String(kv[1]).split(" ", false)
		if parts.size() >= 2 and parts[0] == "B":
			var bpm := parts[1].to_float() / 1000.0
			if bpm > 0.0:
				raw.append({"tick": String(kv[0]).to_float(), "bpm": bpm})
	if raw.is_empty():
		raw.append({"tick": 0.0, "bpm": 120.0})
	raw.sort_custom(func(a, b): return float(a["tick"]) < float(b["tick"]))
	if float(raw[0]["tick"]) > 0.0:
		raw.insert(0, {"tick": 0.0, "bpm": raw[0]["bpm"]})

	var t := 0.0
	for i in raw.size():
		if i > 0:
			var prev: Dictionary = raw[i - 1]
			t += (float(raw[i]["tick"]) - float(prev["tick"])) / resolution * 60.0 / float(prev["bpm"])
		raw[i]["time"] = t
	tempos = raw


## Converte uma posição em ticks para segundos, respeitando as mudanças de BPM.
func tick_to_time(tick: float) -> float:
	var seg: Dictionary = tempos[0]
	for tp in tempos:
		if float(tp["tick"]) <= tick:
			seg = tp
		else:
			break
	return float(seg["time"]) + (tick - float(seg["tick"])) / resolution * 60.0 / float(seg["bpm"])


func get_notes(difficulty: String, extra_offset: float = 0.0) -> Array[ChartNote]:
	var notes: Array[ChartNote] = []
	var phrases: Array[Vector2] = []   # frases de especial (início, fim) em segundos
	var lines: Array = sections.get(DIFF_SECTIONS.get(difficulty, ""), [])
	# agrupa por tick: trastes (com duração) e marcadores
	var groups := {}   # tick -> {"frets": {traste: duração}, "force": bool, "tap": bool}
	for line in lines:
		var kv := _split_kv(line)
		if kv.size() != 2:
			continue
		var parts := String(kv[1]).split(" ", false)
		var tick := String(kv[0]).to_float()
		if parts.size() >= 3 and parts[0] == "S" and parts[1] == "2":
			var t0 := tick_to_time(tick) + offset + extra_offset
			var t1 := tick_to_time(tick + parts[2].to_float()) + offset + extra_offset
			phrases.append(Vector2(t0 - 0.001, t1 - 0.001))
			continue
		if parts.size() < 3 or parts[0] != "N":
			continue
		var fret := parts[1].to_int()
		if not groups.has(tick):
			groups[tick] = {"frets": {}, "force": false, "tap": false}
		var g: Dictionary = groups[tick]
		if fret == 5:
			g["force"] = true
		elif fret == 6:
			g["tap"] = true
		elif (fret >= 0 and fret <= 4) or fret == 7:
			(g["frets"] as Dictionary)[fret] = parts[2].to_float()
	var ticks := groups.keys()
	ticks.sort()
	var hopo_ticks := resolution / 3.0          # 1/12 = 64 ticks em 192
	var prev_tick := -1.0e9
	var prev_frets: Array = []
	for tick in ticks:
		var g: Dictionary = groups[tick]
		var frets: Dictionary = g["frets"]
		if frets.is_empty():
			continue
		var keys: Array = frets.keys()
		var kind := 0
		if keys.size() == 1:
			var natural: bool = (float(tick) - prev_tick) <= hopo_ticks and not prev_frets.has(keys[0])
			if bool(g["force"]):
				natural = not natural
			kind = 1 if natural else 0
		if bool(g["tap"]):
			kind = 2
		for fret in keys:
			var length: float = frets[fret]
			var n := ChartNote.new()
			n.lane = 5 if int(fret) == 7 else int(fret)
			n.kind = kind
			n.time = tick_to_time(float(tick)) + offset + extra_offset
			n.end_time = n.time
			if length > 0.0:
				var end_t := tick_to_time(float(tick) + length) + offset + extra_offset
				if end_t - n.time >= 0.18:            # sustain só com duração de verdade
					n.end_time = end_t
			notes.append(n)
		prev_tick = float(tick)
		prev_frets = keys
	notes.sort_custom(func(a: ChartNote, b: ChartNote): return a.time < b.time)
	if phrases.is_empty():
		phrases = _auto_phrases(notes)
	_assign_phrases(notes, phrases)
	return notes


## Marcadores de seção ([Events]: E "section Nome") como [{time, name}].
func section_marks(extra_offset: float = 0.0) -> Array:
	var out: Array = []
	for line in sections.get("Events", []):
		var kv := _split_kv(line)
		if kv.size() != 2:
			continue
		var v := String(kv[1])
		var i := v.find("section ")
		if not v.begins_with("E") or i < 0:
			continue
		var name := v.substr(i + 8).replace("\"", "").strip_edges()
		out.append({"time": tick_to_time(String(kv[0]).to_float()) + offset + extra_offset, "name": name})
	return out


## Charts sem frases de especial (como os gerados automaticamente) ganham frases:
## uma a cada ~20 s, com uns 3,5 s de notas.
static func _auto_phrases(notes: Array[ChartNote]) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if notes.size() < 20:
		return out
	var next_t := notes[0].time + 12.0
	var i := 0
	while i < notes.size():
		if notes[i].time >= next_t:
			var start := notes[i].time
			var count := 0
			var j := i
			while j < notes.size() and notes[j].time < start + 3.5:
				count += 1
				j += 1
			if count >= 4:
				var end_t := notes[j - 1].time + 0.01
				out.append(Vector2(start - 0.01, end_t))
				next_t = end_t + 20.0
			else:
				next_t = start + 2.0
			i = j
		else:
			i += 1
	return out


static func _assign_phrases(notes: Array[ChartNote], phrases: Array[Vector2]) -> void:
	for p in phrases.size():
		var r := phrases[p]
		for n in notes:
			if n.time >= r.x and n.time < r.y:
				n.phrase = p


## Duração de uma batida (s) no instante dado, para o especial durar o mesmo número de batidas.
func seconds_per_beat_at(time: float) -> float:
	var seg: Dictionary = tempos[0]
	for tp in tempos:
		if float(tp["time"]) + offset <= time:
			seg = tp
		else:
			break
	return 60.0 / float(seg["bpm"])


## Tempos (em segundos) de cada batida, para desenhar as linhas da pista.
func beat_times(until_time: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var tick := 0.0
	while out.size() < 100000:
		var t := tick_to_time(tick) + offset
		if t > until_time:
			break
		out.append(t)
		tick += resolution
	return out


static func _split_kv(line: String) -> Array:
	var i := line.find("=")
	if i < 0:
		return []
	var k := line.substr(0, i).strip_edges()
	var v := line.substr(i + 1).strip_edges()
	if v.length() >= 2 and v.begins_with("\"") and v.ends_with("\""):
		v = v.substr(1, v.length() - 2)
	return [k, v]
