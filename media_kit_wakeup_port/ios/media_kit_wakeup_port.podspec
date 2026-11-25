Pod::Spec.new do |s|
  s.name             = 'media_kit_wakeup_port'
  s.version          = '1.0.0'
  s.summary          = 'Native libmpv wakeup callback for package:media_kit'
  s.description      = <<-DESC
  Posts libmpv's wakeup callback to a Dart port instead of a Dart NativeCallable,
  so a wakeup racing Flutter's isolate shutdown is a no-op rather than fatal.
                       DESC
  s.homepage         = 'https://github.com/media-kit/media-kit.git'
  s.license          = { :file => '../../LICENSE' }
  s.author           = { 'Hitesh Kumar Saini' => 'saini123hitesh@gmail.com' }
  s.source           = { :path => '.' }
  # Relative import so iOS and Android share the C source. Podspecs cannot
  # reference files above their own directory.
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '12.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
