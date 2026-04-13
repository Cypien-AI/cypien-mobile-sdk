# Changelog

All notable changes to the Cypien Mobile SDK will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [1.0.0] - 2026-04-13

### Added
- Initial stable release of Cypien Mobile SDK
- iOS SDK with Swift Package Manager (SPM) support
- Android SDK with Maven/GitHub Packages support
- React Native bridge with npm package support
- Flutter plugin with pub.dev support

### Core Features
- **Session Management**: Automatic session tracking with 30-minute timeout
- **Screen Tracking**: Page view tracking with path and metadata
- **Interest Management**: 
  - Backend-based interest assignment
  - UTM override support (30-day expiry)
  - Manual interest detection API
  - Sub-interest computation from hierarchy
- **Content Personalization**:
  - Dynamic product description fetch
  - Dynamic image replacement
  - Tag-based content slot system
- **A/B Testing**:
  - Variant assignment with persistence
  - Automatic exposure tracking
  - Test evaluation API
- **Dynamic Content**:
  - Show/hide/replace actions
  - Condition-based rules
  - Screen-based evaluation
- **Triggers**:
  - Popup, banner, toast, bottomSheet support
  - Condition-based firing (scroll, inactivity, time)
  - Max show count and cooldown support
- **E-commerce Events**:
  - GA4-compatible event tracking
  - view_item, add_to_cart, purchase, etc.
- **UTM Tracking**:
  - Deep link parsing
  - Parameter extraction and storage
  - Override rule matching (QUERY, PATH, STORAGE)
- **GDPR Compliance**:
  - optOut/optIn methods
  - User data deletion
  - Privacy manifest support (iOS)

### Platform Support
- **iOS**: 13.0+
- **Android**: API 21+ (Android 5.0)
- **React Native**: 0.70+
- **Flutter**: 3.0+

### Security
- No PII collection
- Anonymous user ID generation
- Local data encryption (Android EncryptedSharedPreferences)
- HTTPS-only communication

### Documentation
- Integration guide for all platforms
- API reference documentation
- Customer cheat sheet
- Integration test guide
- Privacy compliance guide

---

## [Unreleased]

### Planned for 1.1.0
- [ ] Push notification tracking
- [ ] In-app message support
- [ ] Enhanced analytics dashboard
- [ ] Custom event properties validation
- [ ] Batch event upload optimization

---

## Release Notes Template

### [Version] - YYYY-MM-DD

#### Added
- New features

#### Changed
- Changes in existing functionality

#### Deprecated
- Soon-to-be removed features

#### Removed
- Now removed features

#### Fixed
- Bug fixes

#### Security
- Security improvements

---

## Version Compatibility

| SDK Version | iOS | Android | RN | Flutter | Backend |
|-------------|-----|---------|-----|---------|---------|
| 1.0.0 | 13.0+ | 21+ | 0.70+ | 3.0+ | 2.0+ |

## Migration Guides

### Upgrading to 1.0.0
This is the initial stable release. No migration needed for new integrations.
