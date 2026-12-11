Pod::Spec.new do |s|
  s.name = 'fmlink_usb'
  s.version = '0.1.0'
  s.summary = 'USB MIDI SysEx transport'
  s.license = { :type => 'Apache-2.0' }
  s.homepage = 'https://fmthings.com'
  s.author = 'fmthings'
  s.source = { :path => '.' }
  s.source_files = 'fmlink_usb/Sources/fmlink_usb/*.swift'
  s.resource_bundles = { 'fmlink_usb_privacy' => ['fmlink_usb/Sources/fmlink_usb/PrivacyInfo.xcprivacy'] }
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  s.swift_version = '5.9'
end
