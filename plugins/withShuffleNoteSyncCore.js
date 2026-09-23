const fs = require('fs');
const path = require('path');
const { withDangerousMod, withEntitlementsPlist, withPodfileProperties } = require('@expo/config-plugins');

const MARKER_START = '# @generated begin shufflenote-sync-core-package';
const MARKER_END = '# @generated end shufflenote-sync-core-package';

const RUBY_HELPER = `${MARKER_START}
def shufflenote_link_sync_core_package(installer)
  project = installer.pods_project
  target = project.targets.find { |candidate| candidate.name == 'ShuffleNoteCloudKit' }
  raise 'ShuffleNoteCloudKit pod target not found; cannot link ShuffleNoteSyncCore' unless target

  package_path = '../../packages/ShuffleNoteSyncCore'
  package_name = 'ShuffleNoteSyncCore'

  target.frameworks_build_phase.files.delete_if do |build_file|
    product_ref = build_file.respond_to?(:product_ref) ? build_file.product_ref : nil
    matches = product_ref.respond_to?(:product_name) && product_ref.product_name == package_name
    build_file.remove_from_project if matches
    matches
  end

  project.root_object.package_references.delete_if do |package_reference|
    display_name = package_reference.respond_to?(:display_name) ? package_reference.display_name.to_s : ''
    relative_path = package_reference.respond_to?(:relative_path) ? package_reference.relative_path.to_s : ''
    matches = display_name.end_with?('packages/ShuffleNoteSyncCore') ||
      relative_path.end_with?('packages/ShuffleNoteSyncCore') ||
      display_name == package_name
    package_reference.remove_from_project if matches
    matches
  end

  target.package_product_dependencies.delete_if do |dependency|
    matches = dependency.product_name == package_name
    dependency.remove_from_project if matches
    matches
  end

  package_reference = project.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference)
  package_reference.relative_path = package_path
  project.root_object.package_references << package_reference

  product_dependency = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
  product_dependency.product_name = package_name
  product_dependency.package = package_reference
  target.package_product_dependencies << product_dependency

  build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
  build_file.product_ref = product_dependency
  target.frameworks_build_phase.files << build_file

  target.build_configurations.each do |configuration|
    settings = configuration.build_settings
    existing = Array(settings['SWIFT_INCLUDE_PATHS'] || '$(inherited)')
    include_path = '$(BUILD_DIR)/$(CONFIGURATION)$(EFFECTIVE_PLATFORM_NAME)'
    settings['SWIFT_INCLUDE_PATHS'] = (existing + [include_path]).uniq
  end
end
${MARKER_END}`;

function addHelper(contents) {
  const pattern = new RegExp(`${escapeRegExp(MARKER_START)}[\\s\\S]*?${escapeRegExp(MARKER_END)}\\n?`, 'm');
  const cleaned = contents.replace(pattern, '');
  return `${RUBY_HELPER}\n\n${cleaned}`;
}

function addPostInstallCall(contents) {
  const withoutExistingCalls = contents.replace(/^\s*shufflenote_link_sync_core_package\(installer\)\n/gm, '');
  const postInstallPattern = /(post_install do \|installer\|\n)/;
  if (!postInstallPattern.test(withoutExistingCalls)) {
    throw new Error('Could not find Podfile post_install hook for ShuffleNoteSyncCore linkage');
  }

  return withoutExistingCalls.replace(
    postInstallPattern,
    '$1    shufflenote_link_sync_core_package(installer)\n'
  );
}

function escapeRegExp(value) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function withSyncCorePodfile(config) {
  return withDangerousMod(config, [
    'ios',
    async (modConfig) => {
      const podfilePath = path.join(modConfig.modRequest.platformProjectRoot, 'Podfile');
      const current = fs.readFileSync(podfilePath, 'utf8');
      const next = addPostInstallCall(addHelper(current));
      fs.writeFileSync(podfilePath, next);
      return modConfig;
    },
  ]);
}

function withReactNativeSourceBuild(config) {
  return withPodfileProperties(config, (modConfig) => {
    // React Native 0.83.6 prebuilt React.framework is missing Fabric debug
    // symbols referenced by ExpoModulesCore/RNGestureHandler/RNScreens on the
    // current Xcode 27 simulator link path. Building RN core from source keeps
    // React-debug and React-rendererdebug in the app link set.
    modConfig.modResults['ios.buildReactNativeFromSource'] = 'true';
    return modConfig;
  });
}

function withCloudKitEntitlement(config) {
  return withEntitlementsPlist(config, (modConfig) => {
    const key = 'com.apple.developer.icloud-services';
    const services = Array.isArray(modConfig.modResults[key]) ? modConfig.modResults[key] : [];
    for (const service of ['CloudDocuments', 'CloudKit']) {
      if (!services.includes(service)) {
        services.push(service);
      }
    }
    modConfig.modResults[key] = services;
    return modConfig;
  });
}

module.exports = function withShuffleNoteSyncCore(config) {
  return withSyncCorePodfile(withCloudKitEntitlement(withReactNativeSourceBuild(config)));
};
