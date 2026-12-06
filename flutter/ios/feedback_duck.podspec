#
# CocoaPods fallback podspec for projects that have disabled Swift Package Manager.
#
Pod::Spec.new do |s|
  s.name             = 'feedback_duck'
  s.version          = '3.1.0'
  s.summary          = 'In-app feedback for iOS and Android using the native Feedback Duck UI.'
  s.description      = <<-DESC
Flutter plugin bridging to the native Feedback Duck iOS SDK (SwiftUI form, screenshot markup, voice notes, drafts, bubble, and shake).
                       DESC
  s.homepage         = 'https://feedbackduck.eslamx.com'
  s.license          = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = { 'Eslam Hamouda' => 'https://github.com/FeedbackDuck' }
  s.source           = { :path => '.' }

  s.source_files = 'feedback_duck/Sources/feedback_duck/**/*.swift', 'PodspecSupport/**/*.swift'
  s.dependency 'Flutter'
  s.platform = :ios, '17.0'
  s.swift_version = '6.0'

  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }

  s.resource_bundles = {
    'feedback_duck_privacy' => [
      'feedback_duck/Sources/feedback_duck/Vendor/Resources/PrivacyInfo.xcprivacy'
    ],
    'feedback_duck_resources' => [
      'feedback_duck/Sources/feedback_duck/Vendor/Resources/Localizable.xcstrings',
      'feedback_duck/Sources/feedback_duck/Vendor/Resources/quack-open.caf',
      'feedback_duck/Sources/feedback_duck/Vendor/Resources/quack-sent.caf'
    ]
  }
end
