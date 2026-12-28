Pod::Spec.new do |s|
  s.name                  = 'mediadl'
  s.version               = '0.3.0'
  s.summary               = 'MediaDownloader C++ 解析核心（签名/解析/工具，无网络）'
  s.description           = '纯算法核心库，随应用静态编译进主二进制，Dart FFI 经进程空间解析符号。'
  s.homepage              = 'https://github.com/naipingzai/Flutter_MediaDownloader'
  s.license               = { :type => 'GPL-3.0-or-later' }
  s.authors               = { 'npznnz' => 'npznnz@gmail.com' }
  s.source                = { :path => '.' }
  s.source_files          = '../../native/src/**/*.{cpp,h,cc,hpp}'
  s.public_header_paths   = '../../native/include/mediadl.h'
  s.ios.deployment_target = '12.0'
  s.pod_target_xcconfig   = {
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'CLANG_ENABLE_MODULES' => 'YES',
  }
end
