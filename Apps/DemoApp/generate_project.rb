#!/usr/bin/env ruby
# Regenerates DemoApp.xcodeproj. Requires the `xcodeproj` gem (bundled with CocoaPods installations).
# Usage: ruby Apps/DemoApp/generate_project.rb

require 'fileutils'
require 'xcodeproj'

root = File.expand_path('../..', __dir__)
app_dir = File.join(root, 'Apps', 'DemoApp')
project_path = File.join(app_dir, 'DemoApp.xcodeproj')
FileUtils.rm_rf(project_path)

project = Xcodeproj::Project.new(project_path)
project.instance_variable_set(:@object_version, '77')
project.root_object.compatibility_version = 'Xcode 15.0'
project.root_object.preferred_project_object_version = '77'

target = project.new_target(:application, 'DemoApp', :ios, '26.0')

project.build_configurations.each do |config|
  config.build_settings.merge!(
    'CLANG_ENABLE_MODULES' => 'YES',
    'IPHONEOS_DEPLOYMENT_TARGET' => '26.0',
    'SDKROOT' => 'iphoneos',
    'SWIFT_VERSION' => '6.0'
  )
end

target.build_configurations.each do |config|
  config.build_settings.merge!(
    'ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS' => 'YES',
    'CODE_SIGN_ENTITLEMENTS' => 'DemoApp/DemoApp.entitlements',
    'CODE_SIGN_STYLE' => 'Automatic',
    'CURRENT_PROJECT_VERSION' => '1',
    'DEVELOPMENT_TEAM' => '',
    'ENABLE_PREVIEWS' => 'YES',
    'ENABLE_USER_SCRIPT_SANDBOXING' => 'NO',
    'GENERATE_INFOPLIST_FILE' => 'NO',
    'INFOPLIST_FILE' => 'DemoApp/Info.plist',
    'IPHONEOS_DEPLOYMENT_TARGET' => '26.0',
    'LD_RUNPATH_SEARCH_PATHS' => '$(inherited) @executable_path/Frameworks',
    'MARKETING_VERSION' => '1.0',
    'OTHER_SWIFT_FLAGS' => '$(inherited) -Xfrontend -disable-sandbox',
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.ios-starter.demo',
    'PRODUCT_NAME' => '$(TARGET_NAME)',
    'SWIFT_EMIT_LOC_STRINGS' => 'YES',
    'SWIFT_VERSION' => '6.0',
    'TARGETED_DEVICE_FAMILY' => '1,2'
  )
end

app_group = project.main_group.new_group('DemoApp', 'DemoApp')
sources = Dir.children(File.join(app_dir, 'DemoApp')).select { |name| name.end_with?('.swift') }.sort
sources.each do |name|
  ref = app_group.new_reference(name)
  target.add_file_references([ref])
end
app_group.new_reference('Info.plist')
app_group.new_reference('DemoApp.entitlements')
privacy_ref = app_group.new_reference('PrivacyInfo.xcprivacy')
target.add_resources([privacy_ref])

package_ref = Xcodeproj::Project::Object::XCLocalSwiftPackageReference.new(project, project.generate_uuid)
package_ref.relative_path = '../..'
project.root_object.package_references << package_ref

products = %w[
  StarterCore StarterData StarterAuth StarterEntitlements StarterSync StarterBilling
  StarterFiles StarterOCR StarterAI StarterWorkspace StarterUI
]
products.each do |product|
  dependency = Xcodeproj::Project::Object::XCSwiftPackageProductDependency.new(project, project.generate_uuid)
  dependency.product_name = product
  dependency.package = package_ref
  target.package_product_dependencies << dependency

  build_file = Xcodeproj::Project::Object::PBXBuildFile.new(project, project.generate_uuid)
  build_file.product_ref = dependency
  target.frameworks_build_phase.files << build_file
end

project.save

scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(target)
scheme.set_launch_target(target)
scheme.save_as(project_path, 'DemoApp', true)

puts "Generated #{project_path}"