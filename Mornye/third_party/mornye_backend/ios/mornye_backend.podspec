# The Rust backend of Mornye, staged by Scripts/build-mornye.sh from
# rust_backend/target/ios (bash scripts/build_rust_backend.sh ios).
Pod::Spec.new do |s|
  s.name = 'mornye_backend'
  s.module_name = 'MornyeBackend'
  s.version = '0.1.0'
  s.summary = 'Rust backend bindings for Mornye'
  s.homepage = 'https://mornye.com'
  s.license = { :type => 'LGPL-3.0-only' }
  s.author = { 'Mornye' => 'noreply@mornye.local' }
  s.source = { :path => '.' }
  s.ios.deployment_target = '15.0'
  s.swift_version = '5.0'
  s.static_framework = true
  s.source_files = 'Backend/MornyeBackend.swift'
  s.vendored_frameworks = 'Backend/MornyeBackendFFI.xcframework'
  s.frameworks = 'Security', 'CoreFoundation'
end
