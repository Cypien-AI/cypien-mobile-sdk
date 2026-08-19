Pod::Spec.new do |s|
  s.name         = 'CypienSDKNative'
  s.module_name  = 'CypienSDK'
  s.version      = '1.0.0'
  s.summary      = 'Cypien native iOS SDK'
  s.homepage     = 'https://cypien.io'
  s.license      = { :type => 'MIT', :file => '../LICENSE' }
  s.author       = { 'Cypien' => 'developer@cypien.ai' }
  s.source       = { :path => '.' }
  s.platform     = :ios, '13.0'
  s.swift_version = '5.9'
  s.source_files = 'Sources/CypienSDK/**/*.swift'
  s.resource_bundles = {
    'CypienSDK_Privacy' => ['Sources/CypienSDK/PrivacyInfo.xcprivacy']
  }
end
