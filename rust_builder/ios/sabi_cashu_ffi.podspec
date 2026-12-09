#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint sabi_cashu_ffi.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'sabi_cashu_ffi'
  s.version          = '0.0.1'
  s.summary          = 'Sabi ecash (Cashu/CDK) Rust library, built by cargokit.'
  s.description      = <<-DESC
Builds rust/sabi_cashu_ffi as a static library with cargokit (rustup
targets aarch64-apple-ios, aarch64-apple-ios-sim, x86_64-apple-ios) and
links it whole into this pod. See docs/CASHU.md, "iOS".
                       DESC
  s.homepage         = 'http://example.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Your Company' => 'email@example.com' }

  # This will ensure the source files in Classes/ are included in the native
  # builds of apps using this FFI plugin. Podspec does not support relative
  # paths, so Classes contains a forwarder C file that relatively imports
  # `../src/*` so that the C sources can be shared among all target platforms.
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.dependency 'Flutter'
  # Same as `platform :ios` in ios/Podfile and IPHONEOS_DEPLOYMENT_TARGET in
  # ios/Runner.xcodeproj.
  s.platform = :ios, '15.0'
  s.swift_version = '5.0'

  s.script_phase = {
    :name => 'Build Rust library',
    # First argument is relative path to the `rust` folder, second is name of rust library
    :script => 'sh "$PODS_TARGET_SRCROOT/../cargokit/build_pod.sh" ../../rust/sabi_cashu_ffi sabi_cashu_ffi',
    :execution_position => :before_compile,
    :input_files => ['${BUILT_PRODUCTS_DIR}/cargokit_phony'],
    # Let XCode know that the static library referenced in -force_load below is
    # created by this build step.
    :output_files => ["${BUILT_PRODUCTS_DIR}/libsabi_cashu_ffi.a"],
  }
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    # Flutter.framework does not contain a i386 slice.
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
    # Link every object of the Rust archive: nothing in Swift/ObjC calls the
    # FFI symbols, Dart looks them up at runtime (dlsym), so without
    # -force_load the linker would drop them.
    'OTHER_LDFLAGS' => '-force_load ${BUILT_PRODUCTS_DIR}/libsabi_cashu_ffi.a',
    # Keep the exported (global) symbols when the product is stripped, so
    # flutter_rust_bridge can still find them in release builds.
    'STRIP_STYLE' => 'non-global',
  }
end