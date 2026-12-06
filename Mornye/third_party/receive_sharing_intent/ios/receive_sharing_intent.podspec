# Echo: receive_sharing_intent 1.9.0 ships its iOS code only as a Swift
# package, which `flutter build ios-framework` (CocoaPods) cannot use. This
# podspec builds the same sources as a pod.
Pod::Spec.new do |s|
  s.name             = 'receive_sharing_intent'
  s.version          = '1.9.0'
  s.summary          = 'Receive media, text and files shared from other apps.'
  s.homepage         = 'https://github.com/KasemJaffer/receive_sharing_intent'
  s.license          = { :type => 'Apache-2.0', :file => '../LICENSE' }
  s.author           = { 'Kasem' => 'kasem.jaffer@gmail.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'receive_sharing_intent/Sources/receive_sharing_intent/**/*.swift'
  s.dependency 'Flutter'
  s.frameworks       = 'Photos', 'MobileCoreServices'
  s.platform         = :ios, '13.0'
  s.swift_version    = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
