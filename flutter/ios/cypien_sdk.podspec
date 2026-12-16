Pod::Spec.new do |s|
  s.name             = 'cypien_sdk'
  s.version          = '2.0.0'
  s.summary          = 'Cypien CRO & Analytics SDK — Flutter plugin'
  s.description      = 'Flutter MethodChannel bridge to the native Cypien iOS SDK v2 (Consent, Experiment V2, JSON Recommendations, WebView Bridge).'
  s.homepage         = 'https://cypien.ai'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Cypien' => 'developer@cypien.ai' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*.swift'
  s.dependency 'Flutter'
  s.dependency 'CypienSDK', '~> 2.0'
  s.platform         = :ios, '14.0'
  s.swift_version    = '5.9'
end
