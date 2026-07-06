extends Node

## Autoload: effetti sonori minimali generati proceduralmente a runtime
## (nessun asset audio esterno). Un solo AudioStreamPlayer: i suoni sono
## brevi e non si sovrappongono mai in pratica in un gioco a turni.

const MIX_RATE := 22050

var _player: AudioStreamPlayer

func _ready() -> void:
	_player = AudioStreamPlayer.new()
	add_child(_player)

func play_move() -> void:
	_play(_make_tone(440.0, 0.05))

func play_alert() -> void:
	_play(_make_tone(880.0, 0.15))

func play_attack_hit() -> void:
	_play(_make_sequence([220.0, 110.0], 0.1))

func play_attack_miss() -> void:
	_play(_make_tone(300.0, 0.08))

func play_win() -> void:
	_play(_make_sequence([523.25, 659.25, 783.99, 1046.5], 0.12))

func play_lose() -> void:
	_play(_make_sequence([392.0, 293.66, 220.0], 0.25))

func _play(stream: AudioStreamWAV) -> void:
	_player.stream = stream
	_player.play()

func _make_tone(freq: float, duration: float) -> AudioStreamWAV:
	return _make_sequence([freq], duration)

## Genera un unico buffer con le frequenze in sequenza (una nota dopo
## l'altra), ciascuna con una breve dissolvenza in uscita per evitare click.
func _make_sequence(freqs: Array, note_duration: float) -> AudioStreamWAV:
	var samples_per_note := int(note_duration * MIX_RATE)
	var data := PackedByteArray()
	data.resize(samples_per_note * freqs.size() * 2)
	for n in range(freqs.size()):
		var freq: float = freqs[n]
		for i in range(samples_per_note):
			var t := float(i) / MIX_RATE
			var envelope := 1.0 - (float(i) / samples_per_note)
			var sample := sin(TAU * freq * t) * envelope
			var value: int = clampi(int(sample * 32767.0), -32768, 32767)
			data.encode_s16((n * samples_per_note + i) * 2, value)
	var stream := AudioStreamWAV.new()
	stream.data = data
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = MIX_RATE
	stream.stereo = false
	return stream
