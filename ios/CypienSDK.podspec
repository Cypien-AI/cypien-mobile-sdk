Pod::Spec.new do |s|
  s.name             = 'CypienSDK'
  s.version          = '1.0.0'
  s.summary          = 'Cypien CRO SDK for iOS — personalization, A/B testing, and analytics'
  s.description      = <<-DESC
    Cypien mobile SDK for iOS. Enables personalized product descriptions,
    product images, A/B testing, dynamic content, interest-based targeting,
    and GA4 analytics integration. Firebase Analytics is optional — the SDK
    detects it at runtime via reflection.
  DESC

  s.homepage         = 'https://github.com/Cypien-AI/cypien-mobile-sdk'
  s.license          = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = { 'Cypien' => 'developer@cypien.ai' }
  s.source           = {
    :git => 'https://github.com/Cypien-AI/cypien-mobile-sdk.git',
    :tag => "v#{s.version}"
  }

  s.ios.deployment_target = '13.0'
  s.swift_version         = '5.9'

  s.source_files  = 'Sources/CypienSDK/**/*.{swift}'
  s.resource_bundles = {
    'CypienSDKPrivacy' => ['Sources/CypienSDK/PrivacyInfo.xcprivacy']
  }

  s.frameworks      = 'Foundation', 'UIKit', 'Network'
  s.weak_frameworks = 'SwiftUI', 'FirebaseCore', 'FirebaseAnalytics'
end
