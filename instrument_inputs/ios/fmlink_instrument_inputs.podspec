Pod::Spec.new do |s|
  s.name = 'fmlink_instrument_inputs'
  s.version = '0.1.0'
  s.summary = 'Native instrument sensors'
  s.license = { :type => 'Apache-2.0' }
  s.homepage = 'https://fmthings.com'
  s.author = 'fmthings'
  s.source = { :path => '.' }
  s.source_files = 'fmlink_instrument_inputs/Sources/fmlink_instrument_inputs/*.swift'
  s.resource_bundles = { 'fmlink_instrument_inputs_privacy' => ['fmlink_instrument_inputs/Sources/fmlink_instrument_inputs/PrivacyInfo.xcprivacy'] }
  s.ios.dependency 'Flutter'
  s.ios.deployment_target = '15.0'
  s.swift_version = '5.9'
end
