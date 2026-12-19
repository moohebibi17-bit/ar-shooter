# Checks online for a newer build. The newest APK sits on the 'builds' branch of
# the GitHub repo, next to latest.json: {"build": N, "apk": "<link>", "server": "wss://..."}.
# "server" is where the game's server lives (profiles, friends, mobile data rooms),
# so it can be set or moved without a new build. "google" is the Web client ID for
# Sign in with Google (accounts are on once it is there).
extends Node

signal found

const URL := "https://raw.githubusercontent.com/moohebibi17-bit/ar-shooter/builds/latest.json"

var latest := 0
var apk_url := ""


func _ready() -> void:
	var http := HTTPRequest.new()
	http.timeout = 15.0
	add_child(http)
	http.request_completed.connect(_on_done.bind(http))
	http.request(URL + "?t=%d" % int(Time.get_unix_time_from_system()))


func _on_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, http: HTTPRequest) -> void:
	http.queue_free()
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var data = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		return
	latest = int(data.get("build", 0))
	apk_url = str(data.get("apk", ""))
	var server := str(data.get("server", ""))
	if server.begins_with("wss://"):
		Online.use_server(server)
	var google := str(data.get("google", ""))
	if google.ends_with(".apps.googleusercontent.com"):
		Online.use_google_client(google)
	if available():
		found.emit()


func available() -> bool:
	return latest > BuildInfo.BUILD and apk_url.begins_with("https://")


## Opens the APK link: the phone downloads it, then tap it to install.
func download() -> void:
	if available():
		OS.shell_open(apk_url)
