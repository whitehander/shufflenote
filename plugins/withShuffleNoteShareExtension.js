const fs = require('fs');
const path = require('path');
const { withDangerousMod, withEntitlementsPlist, withInfoPlist, withXcodeProject } = require('@expo/config-plugins');

const GROUP = 'group.com.whitehander.shufflenote';
const TARGET = 'ShuffleNoteShareExtension';

function withShareEntitlements(config) {
  return withEntitlementsPlist(config, ({ modResults, ...rest }) => {
    const groups = Array.isArray(modResults['com.apple.security.application-groups']) ? modResults['com.apple.security.application-groups'] : [];
    modResults['com.apple.security.application-groups'] = [...new Set([...groups, GROUP])];
    return { ...rest, modResults };
  });
}

function withShareScheme(config) {
  return withInfoPlist(config, ({ modResults, ...rest }) => {
    const schemes = modResults.CFBundleURLTypes ?? [];
    if (!schemes.some((entry) => (entry.CFBundleURLSchemes ?? []).includes('shufflenote'))) {
      schemes.push({ CFBundleURLName: 'com.whitehander.shufflenote', CFBundleURLSchemes: ['shufflenote'] });
    }
    modResults.CFBundleURLTypes = schemes;
    return { ...rest, modResults };
  });
}

function withShareSources(config) {
  return withDangerousMod(config, ['ios', async (modConfig) => {
    const source = path.join(modConfig.modRequest.projectRoot, 'native/ios/ShareExtension');
    const destination = path.join(modConfig.modRequest.platformProjectRoot, TARGET);
    fs.rmSync(destination, { recursive: true, force: true });
    fs.cpSync(source, destination, { recursive: true });
    return modConfig;
  }]);
}

function ensurePackage(project, targetUuid, packagePath, packageName) {
  const root = project.hash.project.objects;
  const rootProject = root.PBXProject[project.hash.project.rootObject];
  rootProject.packageReferences ??= [];
  const refs = root.XCLocalSwiftPackageReference ?? (root.XCLocalSwiftPackageReference = {});
  const existing = Object.entries(refs).find(([key, ref]) => key.endsWith('_comment') === false && ref.relativePath === packagePath);
  let refKey = existing?.[0];
  if (!refKey) {
    refKey = project.generateUuid();
    refs[refKey] = { isa: 'XCLocalSwiftPackageReference', relativePath: packagePath };
    refs[`${refKey}_comment`] = `XCLocalSwiftPackageReference "${packagePath}"`;
    rootProject.packageReferences.push({ value: refKey, comment: `XCLocalSwiftPackageReference "${packagePath}"` });
  }
  const deps = root.XCSwiftPackageProductDependency ?? (root.XCSwiftPackageProductDependency = {});
  let depKey = Object.entries(deps).find(([key, dep]) => !key.endsWith('_comment') && dep.productName === packageName && dep.package?.value === refKey)?.[0];
  if (!depKey) {
    depKey = project.generateUuid();
    deps[depKey] = { isa: 'XCSwiftPackageProductDependency', package: { value: refKey, comment: `XCLocalSwiftPackageReference "${packagePath}"` }, productName: packageName };
    deps[`${depKey}_comment`] = `XCSwiftPackageProductDependency "${packageName}"`;
    const targetObject = project.pbxNativeTargetSection()[targetUuid];
    targetObject.packageProductDependencies ??= [];
    targetObject.packageProductDependencies.push({ value: depKey, comment: `XCSwiftPackageProductDependency "${packageName}"` });
    const buildFile = project.generateUuid();
    root.PBXBuildFile[buildFile] = { isa: 'PBXBuildFile', productRef: depKey };
    root.PBXBuildFile[`${buildFile}_comment`] = `${packageName} in Frameworks`;
    const frameworksPhase = targetObject.buildPhases.map((entry) => entry.value).find((id) => root.PBXFrameworksBuildPhase[id]);
    if (frameworksPhase) root.PBXFrameworksBuildPhase[frameworksPhase].files.push({ value: buildFile, comment: `${packageName} in Frameworks` });
  }
}

function configureTarget(project, targetUuid, bundleId) {
  const targetObject = project.pbxNativeTargetSection()[targetUuid];
  if (targetObject.buildPhases.length === 0) {
    project.addBuildPhase([], 'PBXSourcesBuildPhase', 'Sources', targetUuid);
    project.addBuildPhase([], 'PBXFrameworksBuildPhase', 'Frameworks', targetUuid);
    project.addBuildPhase([], 'PBXResourcesBuildPhase', 'Resources', targetUuid);
  }
  const groupName = TARGET;
  const targetFiles = [
    'ShareViewController.swift', 'ShareInputLoader.swift', 'SafariPreprocessing.js',
    'ko.lproj/Localizable.strings', 'en.lproj/Localizable.strings',
  ];
  targetFiles.forEach((relative) => {
    const file = path.join(TARGET, relative);
    if (/\.swift$/.test(relative)) project.addSourceFile(file, { target: targetUuid }, groupName);
    else project.addResourceFile(file, { target: targetUuid }, groupName);
  });
  const configList = project.pbxXCConfigurationList()[targetObject.buildConfigurationList];
  for (const entry of configList?.buildConfigurations ?? []) {
    const config = project.pbxXCBuildConfigurationSection()[entry.value];
    if (!config?.buildSettings) continue;
    Object.assign(config.buildSettings, {
      PRODUCT_BUNDLE_IDENTIFIER: bundleId,
      INFOPLIST_FILE: `${TARGET}/Info.plist`,
      CODE_SIGN_ENTITLEMENTS: `${TARGET}/ShareExtension.entitlements`,
      APPLICATION_EXTENSION_API_ONLY: 'YES',
      SKIP_INSTALL: 'YES',
      SWIFT_VERSION: '5.0',
      IPHONEOS_DEPLOYMENT_TARGET: '15.1',
      TARGETED_DEVICE_FAMILY: '1,2',
      GENERATE_INFOPLIST_FILE: 'NO',
      PRODUCT_NAME: TARGET,
      CODE_SIGN_STYLE: 'Automatic',
      DEVELOPMENT_TEAM: '52S49Y5M5W',
      LD_RUNPATH_SEARCH_PATHS: '"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"',
    });
  }
  ensurePackage(project, targetUuid, '../packages/ShuffleNoteShareCore', 'ShuffleNoteShareCore');

  const objects = project.hash.project.objects;
  const extensionProduct = targetObject.productReference;
  const host = project.getFirstTarget();
  const dependencySection = objects.PBXTargetDependency ?? {};
  const hasHostDependency = host.firstTarget.dependencies.some((dependency) => {
    const targetDependency = dependencySection[dependency.value];
    return targetDependency?.target === targetUuid;
  });
  if (!hasHostDependency) project.addTargetDependency(host.uuid, [targetUuid]);
  const embedEntry = Object.entries(objects.PBXCopyFilesBuildPhase ?? {}).find(([key, phase]) => !key.endsWith('_comment') && phase.dstSubfolderSpec === '13' && phase.files?.some((file) => {
    const buildFile = objects.PBXBuildFile?.[file.value];
    return buildFile?.fileRef === extensionProduct;
  }));
  const embedPhase = embedEntry?.[1];
  if (embedPhase) {
    embedPhase.name = '"Embed App Extensions"';
    objects.PBXCopyFilesBuildPhase[`${embedEntry[0]}_comment`] = 'Embed App Extensions';
    const embedBuildId = embedPhase.files.find((file) => objects.PBXBuildFile?.[file.value]?.fileRef === extensionProduct)?.value;
    if (embedBuildId) objects.PBXBuildFile[embedBuildId].settings = { ATTRIBUTES: ['CodeSignOnCopy', 'RemoveHeadersOnCopy'] };
  }
  if (!embedPhase) {
    const phase = project.addBuildPhase([], 'PBXCopyFilesBuildPhase', 'Embed App Extensions', host.uuid, 'app_extension');
    const phaseId = phase.uuid;
    const buildId = project.generateUuid();
    objects.PBXBuildFile[buildId] = { isa: 'PBXBuildFile', fileRef: extensionProduct, settings: { ATTRIBUTES: ['CodeSignOnCopy', 'RemoveHeadersOnCopy'] } };
    objects.PBXBuildFile[`${buildId}_comment`] = `${TARGET}.appex in Embed App Extensions`;
    objects.PBXCopyFilesBuildPhase[phaseId].files.push({ value: buildId, comment: `${TARGET}.appex in Embed App Extensions` });
  } else {
    const buildFile = Object.values(objects.PBXBuildFile).find((file) => file?.fileRef === extensionProduct);
    if (buildFile) buildFile.settings = { ATTRIBUTES: ['CodeSignOnCopy', 'RemoveHeadersOnCopy'] };
  }
  return project;
}

function withShareTarget(config) {
  return withXcodeProject(config, (modConfig) => {
    const project = modConfig.modResults;
    let targetUuid = project.findTargetKey(TARGET);
    if (!targetUuid) targetUuid = project.addTarget(TARGET, 'app_extension', TARGET, 'com.whitehander.shufflenote.ShareExtension').uuid;
    const targetObject = project.pbxNativeTargetSection()[targetUuid];
    targetObject.packageProductDependencies ??= [];
    configureTarget(project, targetUuid, 'com.whitehander.shufflenote.ShareExtension');
    return modConfig;
  });
}

module.exports = (config) => withShareTarget(withShareSources(withShareScheme(withShareEntitlements(config))));
