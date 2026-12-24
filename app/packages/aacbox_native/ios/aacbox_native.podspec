Pod::Spec.new do |s|
  s.name             = 'aacbox_native'
  s.version          = '1.0.0'
  s.summary          = 'Natywna część aplikacji aacbox.'
  s.homepage         = 'https://akappstudio.pl'
  s.license          = { :type => 'Proprietary', :text => 'akApp Studio' }
  s.author           = { 'akApp Studio' => 'akappstudio.pl' }
  s.source           = { :path => '.' }
  s.source_files     = 'aacbox_native/Sources/aacbox_native/**/*.swift'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
