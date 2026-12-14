extends Node
## Independent field recordings follow the simulation. Keeping the hot wood
## separate from the flames lets it keep snapping as the last flame dies.

const FLAME := preload("res://sound/flame.ogg")
const COALS := preload("res://sound/coals.ogg")
const STEAM := preload("res://sound/steam.ogg")
const FOREST := preload("res://sound/forest.ogg")

var _players: Array[AudioStreamPlayer] = []
var _target := Vector4(0.0, 0.0, 0.0, 0.12)
var _gain := Vector4.ZERO
var _muted := false


func _ready() -> void:
	# Random start points without consuming the simulation's random sequence.
	var rng := RandomNumberGenerator.new()
	for stream: AudioStreamOggVorbis in [FLAME, COALS, STEAM, FOREST]:
		stream.loop = true
		var player := AudioStreamPlayer.new()
		player.stream = stream
		player.volume_db = -80.0
		add_child(player)
		player.play(rng.randf() * stream.get_length())
		_players.append(player)


func mix_fire(fire: float, coals: float, wet: float, wind: float) -> void:
	# A little forest ambience remains in still air. Wet tracks evaporation.
	_target = Vector4(
		sqrt(clampf(fire, 0.0, 1.0)),
		sqrt(clampf(coals, 0.0, 1.0)),
		sqrt(clampf(wet, 0.0, 1.0)),
		lerpf(0.12, 1.0, clampf(wind, 0.0, 1.0))
	)


func set_muted(value: bool) -> void:
	_muted = value


func set_playback(rate: float) -> void:
	# Slow the flames, crackles and steam with the fire. Keep the forest bed natural.
	for player in _players:
		if player.stream != FOREST:
			player.pitch_scale = rate


func _process(delta: float) -> void:
	# Smooth rapid solver fluctuations, with a shorter fade for the mute button.
	var goal := Vector4.ZERO if _muted else _target
	var rate := 55.0 if _muted else 7.0
	_gain = _gain.lerp(goal, 1.0 - exp(-rate * delta))
	for i in _players.size():
		var player := _players[i]
		if _gain[i] < 0.0001:
			if not player.stream_paused:
				player.volume_db = -80.0
				player.stream_paused = true
		else:
			player.volume_linear = _gain[i]
			if player.stream_paused:
				player.stream_paused = false


# Movie Maker mixes once per rendered frame. Stop a few frames before quitting
# a scripted recording so Godot can retire the last playback handles.
func stop_audio() -> void:
	set_process(false)
	for player in _players:
		player.stop()
		player.stream = null


func _exit_tree() -> void:
	stop_audio()
	if not Engine.get_write_movie_path().is_empty():
		return
	# Godot queues playback retirement until the mixer runs. Bound the wait
	# in case the driver is suspended (e.g. the app lost audio focus).
	var capture := AudioEffectCapture.new()
	var slot := AudioServer.get_bus_effect_count(0)
	AudioServer.add_bus_effect(0, capture)
	var end := Time.get_ticks_msec() + 100
	while capture.get_frames_available() < 1024 and Time.get_ticks_msec() < end:
		OS.delay_msec(1)
	AudioServer.remove_bus_effect(0, slot)
