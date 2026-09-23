const fs = require('fs');
const path = require('path');
const { withDangerousMod, withEntitlementsPlist } = require('@expo/config-plugins');

const MARKER_START = '# @generated begin shufflenote-sync-core-package';
const MARKER_END = '# @generated end shufflenote-sync-core-package';

const RUBY_HELPER = `${MARKER_START}
def shufflenote_link_sync_core_package(installer)
  project = installer.pods_project
  target = project.targets.find { |candidate| candidate.name == 'ShuffleNoteCloudKit' }
  raise 'ShuffleNoteCloudKit pod target not found; cannot link ShuffleNoteSyncCore' unless target

  package_path = '../../packages/ShuffleNoteSyncCore'
  package_name = 'ShuffleNoteSyncCore'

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

  target.frameworks_build_phase.files.delete_if do |build_file|
    product_ref = build_file.respond_to?(:product_ref) ? build_file.product_ref : nil
    file_ref = build_file.respond_to?(:file_ref) ? build_file.file_ref : nil
    matches = (product_ref.respond_to?(:product_name) && product_ref.product_name == package_name) ||
      (product_ref.nil? && file_ref.nil?)
    build_file.remove_from_project if matches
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
  if (/^\s*shufflenote_link_sync_core_package\(installer\)/m.test(contents)) {
    return contents;
  }

  const postInstallPattern = /(post_install do \|installer\|\n)/;
  if (!postInstallPattern.test(contents)) {
    throw new Error('Could not find Podfile post_install hook for ShuffleNoteSyncCore linkage');
  }

  return contents.replace(postInstallPattern, '$1    shufflenote_link_sync_core_package(installer)\n');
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
  return withSyncCorePodfile(withCloudKitEntitlement(config));
};
