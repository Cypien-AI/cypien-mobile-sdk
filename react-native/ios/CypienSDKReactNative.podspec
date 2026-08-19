Pod::Spec.new do |s|
  s.name         = 'CypienSDKReactNative'
  s.module_name  = 'CypienSDKReactNative'
  s.version      = '1.0.0'
  s.summary      = 'Cypien CRO SDK — React Native bridge'
  s.homepage     = 'https://cypien.io'
  s.license      = 'MIT'
  s.author       = { 'Cypien' => 'developer@cypien.ai' }
  s.source       = { :path => '.' }
  s.platform     = :ios, '13.0'
  s.swift_version = '5.9'

  s.source_files = 'CypienSDKModule.{h,m,mm}', 'CypienRNBridge.swift'

  s.dependency 'React-Core'
  s.dependency 'CypienSDKNative', '~> 1.0'
end
