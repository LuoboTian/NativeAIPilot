Pod::Spec.new do |s|
  release = '0.1.0-alpha.3'
  s.name = 'NativeAIPilot'
  s.version = release
  s.summary = 'Register native app actions and review model proposals on iOS.'
  s.homepage = 'https://github.com/LuoboTian/NativeAIPilot'
  s.license = { :type => 'MIT', :file => 'LICENSE' }
  s.author = 'NativeAIPilot Contributors'
  s.source = { :git => 'https://github.com/LuoboTian/NativeAIPilot.git', :tag => release }
  s.ios.deployment_target = '15.0'
  s.requires_arc = true
  s.default_subspecs = 'Core', 'NLU', 'AI', 'Chat', 'Speech'

  { 'Core' => 'NAPCore', 'NLU' => 'PilotNLU', 'AI' => 'PilotAI',
    'Chat' => 'PilotChat', 'Speech' => 'PilotSpeech' }.each do |name, folder|
    s.subspec name do |sub|
      sub.preserve_paths = 'tools/swift-plugin/*' if name == 'Core'
      sub.source_files = "sdk/ios/#{folder}/**/*.{h,m}"
      sub.public_header_files = "sdk/ios/#{folder}/include/*.h"
      sub.dependency 'NativeAIPilot/Core' if name == 'AI'
      sub.dependency 'NativeAIPilot/AI' if name == 'Chat'
      sub.frameworks = 'AVFoundation', 'Speech' if name == 'Speech'
    end
  end
end
