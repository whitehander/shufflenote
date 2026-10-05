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
    refs[`${refKey}_comment`] = 'ShuffleNoteShareCore';
    rootProject.packageReferences.push({ value: refKey, comment: 'ShuffleNoteShareCore' });
  }
  const deps = root.XCSwiftPackageProductDependency ?? (root.XCSwiftPackageProductDependency = {});
  let depKey = Object.entries(deps).find(([key, dep]) => !key.endsWith('_comment') && dep.productName === packageName && (typeof dep.package === 'string' ? dep.package : dep.package?.value) === refKey)?.[0];
  if (!depKey) {
    depKey = project.generateUuid();
    deps[depKey] = { isa: 'XCSwiftPackageProductDependency', package: refKey, productName: packageName };
    deps[`${depKey}_comment`] = `XCSwiftPackageProductDependency ${packageName}`;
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

function configureTarget(project, targetUuid, bundleId, appVersion, buildNumber) {
  const targetObject = project.pbxNativeTargetSection()[targetUuid];
  if (targetObject.buildPhases.length === 0) {
    project.addBuildPhase([], 'PBXSourcesBuildPhase', 'Sources', targetUuid);
    project.addBuildPhase([], 'PBXFrameworksBuildPhase', 'Frameworks', targetUuid);
    project.addBuildPhase([], 'PBXResourcesBuildPhase', 'Resources', targetUuid);
  }
  let groupKey = project.findPBXGroupKey({ name: TARGET });
  if (!groupKey) {
    const group = project.addPbxGroup([], TARGET, '.');
    groupKey = group.uuid;
    const rootProject = project.hash.project.objects.PBXProject[project.hash.project.rootObject];
    project.addToPbxGroup(groupKey, rootProject.mainGroup);
  }
  if (!project.findPBXGroupKey({ name: 'Resources' })) {
    const resourcesGroup = project.addPbxGroup([], 'Resources', '.');
    const rootProject = project.hash.project.objects.PBXProject[project.hash.project.rootObject];
    project.addToPbxGroup(resourcesGroup.uuid, rootProject.mainGroup);
  }
  const targetFiles = [
    'ShareViewController.swift', 'ShareInputLoader.swift', 'ShareEditorDraft.swift', 'SafariPreprocessing.js',
    'ko.lproj/Localizable.strings', 'en.lproj/Localizable.strings',
  ];
  targetFiles.forEach((relative) => {
    const file = path.join(TARGET, relative);
    if (/\.swift$/.test(relative)) project.addSourceFile(file, { target: targetUuid }, groupKey);
    else project.addResourceFile(file, { target: targetUuid }, groupKey);
  });
  const configList = project.pbxXCConfigurationList()[targetObject.buildConfigurationList];
  for (const entry of configList?.buildConfigurations ?? []) {
    const config = project.pbxXCBuildConfigurationSection()[entry.value];
    if (!config?.buildSettings) continue;
    Object.assign(config.buildSettings, {
      PRODUCT_BUNDLE_IDENTIFIER: bundleId,
      MARKETING_VERSION: appVersion,
      CURRENT_PROJECT_VERSION: buildNumber,
      INFOPLIST_FILE: `${TARGET}/Info.plist`,
      CODE_SIGN_ENTITLEMENTS: `${TARGET}/ShareExtension.entitlements`,
      APPLICATION_EXTENSION_API_ONLY: 'YES',
      SKIP_INSTALL: 'YES',
      SWIFT_VERSION: '5.0',
      IPHONEOS_DEPLOYMENT_TARGET: '15.1',
      TARGETED_DEVICE_FAMILY: '"1,2"',
      GENERATE_INFOPLIST_FILE: 'YES',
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
  const matchingEmbedPhases = (host.firstTarget.buildPhases ?? [])
    .map((entry) => ({ id: entry.value, phase: objects.PBXCopyFilesBuildPhase?.[entry.value] }))
    .filter(({ phase }) => String(phase?.dstSubfolderSpec) === '13' && phase.files?.some((file) => objects.PBXBuildFile?.[file.value]?.fileRef === extensionProduct));
  let embedEntry = matchingEmbedPhases.find(({ phase }) => String(phase.name ?? '').replace(/^"|"$/g, '') === 'Embed App Extensions') ?? matchingEmbedPhases[0];
  for (const duplicate of matchingEmbedPhases) {
    if (duplicate === embedEntry) continue;
    host.firstTarget.buildPhases = host.firstTarget.buildPhases.filter((entry) => entry.value !== duplicate.id);
    for (const file of duplicate.phase.files ?? []) {
      if (objects.PBXBuildFile?.[file.value]?.fileRef === extensionProduct) {
        delete objects.PBXBuildFile[file.value];
        delete objects.PBXBuildFile[`${file.value}_comment`];
      }
    }
    delete objects.PBXCopyFilesBuildPhase[duplicate.id];
    delete objects.PBXCopyFilesBuildPhase[`${duplicate.id}_comment`];
  }
  if (!embedEntry) {
    const phase = project.addBuildPhase([], 'PBXCopyFilesBuildPhase', 'Embed App Extensions', host.uuid, 'app_extension');
    embedEntry = { id: phase.uuid, phase: objects.PBXCopyFilesBuildPhase[phase.uuid] };
  }
  const { id: embedPhaseId, phase: embedPhase } = embedEntry;
  embedPhase.name = '"Embed App Extensions"';
  objects.PBXCopyFilesBuildPhase[`${embedPhaseId}_comment`] = 'Embed App Extensions';
  const extensionBuildFiles = embedPhase.files.filter((file) => objects.PBXBuildFile?.[file.value]?.fileRef === extensionProduct);
  let embedBuildFile = extensionBuildFiles[0];
  for (const duplicate of extensionBuildFiles.slice(1)) {
    embedPhase.files = embedPhase.files.filter((file) => file.value !== duplicate.value);
    delete objects.PBXBuildFile[duplicate.value];
    delete objects.PBXBuildFile[`${duplicate.value}_comment`];
  }
  if (!embedBuildFile) {
    const buildId = project.generateUuid();
    objects.PBXBuildFile[buildId] = { isa: 'PBXBuildFile', fileRef: extensionProduct };
    objects.PBXBuildFile[`${buildId}_comment`] = `${TARGET}.appex in Embed App Extensions`;
    embedBuildFile = { value: buildId, comment: `${TARGET}.appex in Embed App Extensions` };
    embedPhase.files.push(embedBuildFile);
  }
  objects.PBXBuildFile[embedBuildFile.value].settings = { ATTRIBUTES: ['CodeSignOnCopy', 'RemoveHeadersOnCopy'] };
  return project;
}

function withShareTarget(config) {
  return withXcodeProject(config, (modConfig) => {
    const project = modConfig.modResults;
    const existingTarget = Object.entries(project.pbxNativeTargetSection()).find(([key, target]) =>
      !key.endsWith('_comment') && String(target.name ?? '').replace(/^"|"$/g, '') === TARGET
    );
    let targetUuid = existingTarget?.[0];
    if (!targetUuid) targetUuid = project.addTarget(TARGET, 'app_extension', TARGET, 'com.whitehander.shufflenote.ShareExtension').uuid;
    const targetObject = project.pbxNativeTargetSection()[targetUuid];
    targetObject.packageProductDependencies ??= [];
    configureTarget(
      project,
      targetUuid,
      'com.whitehander.shufflenote.ShareExtension',
      modConfig.version ?? '1.0.0',
      modConfig.ios?.buildNumber ?? '1'
    );
    return modConfig;
  });
}

module.exports = (config) => withShareTarget(withShareSources(withShareScheme(withShareEntitlements(config))));
