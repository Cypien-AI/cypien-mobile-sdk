Pod::Spec.new do |s|
  s.name         = 'CypienSDK'
  s.version      = '1.0.0'
  s.summary      = 'Cypien CRO SDK — React Native bridge'
  s.license      = 'MIT'
  s.author       = { 'Cypien' => 'developer@cypien.ai' }
  s.source       = { :path => '.' }
  s.platform     = :ios, '13.0'

  s.source_files  = 'CypienSDKModule.{h,m,mm}'

  s.dependency 'React-Core'
  # Native iOS SDK (local path during development)
  s.dependency 'CypienSDKNative', '~> 1.0'
end
