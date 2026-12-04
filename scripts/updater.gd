extends Node
## Checks GitHub for a newer version of the game, and updates it.
##
## The game runs straight from a git checkout of github.com/mp3928482/flight-sim, so
## "a newer version" means the repository's main branch has commits this checkout
## doesn't. The check asks GitHub's compare API how far main is ahead of the local
## commit (one anonymous request per start, sending only the commit id). Updating is a
## fast-forward `git pull`, then the game restarts itself.
##
## Nothing happens when the game isn't a git checkout (an exported build), when git
## or the network is missing, or when the checkout has commits GitHub doesn't know
## (someone working on the game: there's nothing to update to).

signal update_available(count: int, summary: String)
signal finished(ok: bool, message: String)

const REPO := "mp3928482/flight-sim"
const BRANCH := "main"

var project_dir := ""
var _http: HTTPRequest


func check() -> void:
	project_dir = ProjectSettings.globalize_path("res://").trim_suffix("/")
	if OS.has_feature("editor_hint") or not DirAccess.dir_exists_absolute(project_dir.path_join(".git")):
		return
	var out := []
	if OS.execute("git", ["-C", project_dir, "rev-parse", "HEAD"], out) != 0 or out.is_empty():
		return
	var sha := str(out[0]).strip_edges()
	if sha.length() < 7:
		return
	_http = HTTPRequest.new()
	_http.timeout = 8.0
	add_child(_http)
	_http.request_completed.connect(_on_compare)
	var url := "https://api.github.com/repos/%s/compare/%s...%s" % [REPO, sha, BRANCH]
	_http.request(url, ["User-Agent: flight-sim-update-check", "Accept: application/vnd.github+json"])


func _on_compare(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_http.queue_free()
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not data is Dictionary:
		return
	# "ahead": main has commits this checkout doesn't, and nothing the other way round.
	if data.get("status", "") != "ahead":
		return
	var count := int(data.get("ahead_by", 0))
	if count <= 0:
		return
	# The newest few changes, by the first line of their commit messages.
	var lines := PackedStringArray()
	var commits: Array = data.get("commits", [])
	for k in range(commits.size() - 1, maxi(commits.size() - 4, -1), -1):
		var msg := str(commits[k].get("commit", {}).get("message", "")).get_slice("\n", 0)
		if not msg.is_empty():
			lines.append(msg)
	update_available.emit(count, " · ".join(lines))


## Pulls the new version and restarts the game. Reports failure through `finished`.
func update_and_restart() -> void:
	var out := []
	var code := OS.execute("git", ["-C", project_dir, "pull", "--ff-only", "origin", BRANCH], out, true)
	if code != 0:
		var why := "\n".join(out).strip_edges().get_slice("\n", 0)
		finished.emit(false, "Couldn't update (%s). In a terminal: cd %s && git pull" % [why, project_dir])
		return
	finished.emit(true, "Updated: restarting…")
	OS.create_process(OS.get_executable_path(), ["--path", project_dir])
	get_tree().quit()
