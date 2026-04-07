Pod::Spec.new do |s|
  s.name             = 'CypienSDKNative'
  s.version          = '1.0.0'
  s.summary          = 'Cypien CRO SDK — native iOS implementation'
  s.description      = <<-DESC
    Client-side conversion rate optimisation SDK for iOS.
    Tracks screen views, touch interactions, scroll depth, session segmentation,
    and reading patterns — all processed on-device, no PII collected.
  DESC

  s.homepage         = 'https://github.com/cypien/mobile-sdk'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'Cypien' => 'sdk@cypien.io' }
  s.source           = {
    :git => 'https://github.com/cypien/mobile-sdk.git',
    :tag => "v#{s.version}"
  }

  s.ios.deployment_target = '13.0'
  s.swift_version         = '5.9'

  s.source_files  = 'Sources/CypienSDK/**/*.{swift}'
  s.resource_bundles = {
    'CypienSDKPrivacy' => ['Sources/CypienSDK/PrivacyInfo.xcprivacy']
  }

  s.frameworks    = 'Foundation', 'UIKit', 'Network'
  s.weak_frameworks = 'SwiftUI', 'FirebaseCore', 'FirebaseAnalytics'
  s.dependency 'Firebase/Core', '~> 10.0'
end
