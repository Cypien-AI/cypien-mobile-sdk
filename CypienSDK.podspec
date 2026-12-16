Pod::Spec.new do |s|
  s.name             = 'CypienSDK'
  s.version          = '2.0.0'
  s.summary          = 'Cypien CRO & Analytics SDK for iOS — analytics, consent, offline queue, and WebView bridge'
  s.description      = <<-DESC
    Cypien mobile SDK v2 for iOS. Provides fail-closed consent telemetry,
    durable offline event queuing, remote config with ETag and SHA-256 verification,
    standard commerce and screen analytics, and native-to-WebView identity bridging.
  DESC

  s.homepage         = 'https://github.com/Cypien-AI/cypien-mobile-sdk'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'Cypien' => 'developer@cypien.ai' }
  s.source           = {
    :git => 'https://github.com/Cypien-AI/cypien-mobile-sdk.git',
    :tag => "v#{s.version}"
  }

  s.ios.deployment_target = '14.0'
  s.swift_version         = '5.9'

  s.source_files  = 'ios/Sources/CypienSDK/**/*.{swift}'
  s.resource_bundles = {
    'CypienSDKPrivacy' => ['ios/Sources/CypienSDK/PrivacyInfo.xcprivacy']
  }

  s.frameworks      = 'Foundation', 'UIKit', 'WebKit', 'Network', 'CoreLocation'
  s.weak_frameworks = 'SwiftUI'
end
