@tool
extends EditorPlugin
# Adds the Android plugin (bin/ArShooterAR.aar), ARCore, Google's QR scanner and
# Sign in with Google (Credential Manager) to the APK.
# The .aar is built from android-plugin/ with: ./gradlew assembleRelease

var _exporter: Exporter


func _enter_tree() -> void:
	_exporter = Exporter.new()
	add_export_plugin(_exporter)


func _exit_tree() -> void:
	remove_export_plugin(_exporter)
	_exporter = null


class Exporter extends EditorExportPlugin:
	func _get_name() -> String:
		return "ArShooterAR"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		return PackedStringArray(["arshooter_ar/bin/ArShooterAR.aar"])

	func _get_android_dependencies(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		return PackedStringArray(["com.google.ar:core:1.58.0",
				"com.google.android.gms:play-services-code-scanner:16.1.0",
				"androidx.credentials:credentials:1.3.0",
				"androidx.credentials:credentials-play-services-auth:1.3.0",
				"com.google.android.libraries.identity.googleid:googleid:1.1.1",
				"com.google.ai.edge.litert:litert:1.4.2"])
