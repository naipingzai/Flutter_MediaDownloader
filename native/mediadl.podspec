Pod::Spec.new do |s|
  s.name                  = 'mediadl'
  s.version               = '0.3.0'
  s.summary               = 'MediaDownloader C++ 解析核心（签名/解析/工具，无网络）'
  s.description           = '纯算法核心库，CocoaPods 编译为动态框架随包分发，Dart FFI 按框架二进制路径加载。'
  s.homepage              = 'https://github.com/naipingzai/Flutter_MediaDownloader'
  s.license               = { :type => 'GPL-3.0-or-later' }
  s.authors               = { 'npznnz' => 'npznnz@gmail.com' }
  s.source                = { :path => '.' }
  s.source_files          = ['src/**/*.{cpp,h,cc,hpp}', 'include/mediadl.h']
  s.public_header_files   = 'include/mediadl.h'
  s.static_framework      = false
  s.ios.deployment_target = '15.0'
  s.pod_target_xcconfig   = {
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'HEADER_SEARCH_PATHS' => '"$(PODS_TARGET_SRCROOT)/src"',
    # CocoaPods 默认隐藏 pod 符号；FFI 需要符号全局可见供 dlsym 解析
    'GCC_SYMBOLS_PRIVATE_EXTERN' => 'NO',
  }
end
