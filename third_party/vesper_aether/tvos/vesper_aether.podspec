#
# VesperTV's AetherEngine player (../README.md). Frameworks/ holds the
# engine (VesperAetherEngine.xcframework + AetherEngine's FFmpeg frameworks)
# when CI built it (tools/apple/build_aether_engine.sh); it is empty in a
# local checkout, and the app then plays everything with mpv.
#
# The engine needs tvos 18 while the app still runs on tvos 15: the
# frameworks are embedded but never linked (the Podfile's post_integrate
# removes their -framework flags), and VesperAetherPlugin loads them at run
# time on 18 or newer only.
#
Pod::Spec.new do |s|
  s.name             = 'vesper_aether'
  s.version          = '0.0.1'
  s.summary          = 'AetherEngine player for VesperTV (iOS / tvOS 18+).'
  s.description      = 'Loads VesperTV\'s AetherEngine bridge on iOS / tvOS 18+ and shows its picture behind Flutter.'
  s.homepage         = 'https://github.com/NoXqc/VesperTV'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'VesperTV' => 'noreply@vespertv.app' }
  s.source           = { :path => '.' }
  s.platform         = :tvos, '15.0'
  s.swift_version    = '5.0'
  s.source_files     = 'Classes/**/*.swift'
  s.vendored_frameworks = 'Frameworks/*.xcframework'
  s.frameworks       = 'UIKit', 'QuartzCore'
  # Like media_kit_video_tvos: no Flutter pod on tvOS; Flutter.framework
  # comes from the host app's Flutter folder.
  s.xcconfig = {
    'FRAMEWORK_SEARCH_PATHS' => '"${PODS_ROOT}/../Flutter"',
  }
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
