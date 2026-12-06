# Mornye's Runner (AppDelegate, backend bridges, cast, Link, widgets), as a
# plugin so the Mornye module runs inside Echo.
Pod::Spec.new do |s|
  s.name = 'mornye_ios_host'
  s.version = '0.1.0'
  s.summary = 'Hosts Mornye inside Echo'
  s.homepage = 'https://mornye.com'
  s.license = { :type => 'LGPL-3.0-only' }
  s.author = { 'Mornye' => 'noreply@mornye.local' }
  s.source = { :path => '.' }
  s.ios.deployment_target = '15.0'
  s.swift_version = '5.0'
  # Linked into Echo with the other static pods (FlutterPluginRegistrant is
  # static too), so ffmpegkit's plugin code is linked only once.
  s.static_framework = true
  s.source_files = 'Classes/**/*.swift'
  s.dependency 'Flutter'
  s.dependency 'mornye_backend'
  s.dependency 'ffmpeg_kit_flutter_new_audio'
  s.frameworks = 'AVFoundation', 'AVKit', 'AuthenticationServices', 'CoreHaptics', 'EventKit', 'EventKitUI', 'MediaPlayer', 'WidgetKit', 'UniformTypeIdentifiers'
end
