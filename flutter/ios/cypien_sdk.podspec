Pod::Spec.new do |s|
  s.name             = 'cypien_sdk'
  s.version          = '1.0.0'
  s.summary          = 'Cypien CRO SDK — Flutter plugin'
  s.description      = 'Flutter MethodChannel bridge to the native Cypien iOS SDK.'
  s.homepage         = 'https://cypien.io'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Cypien' => 'developer@cypien.ai' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*.swift'
  s.dependency 'Flutter'
  s.dependency 'CypienSDKNative', '~> 1.0'
  s.platform         = :ios, '13.0'
  s.swift_version    = '5.9'
end
