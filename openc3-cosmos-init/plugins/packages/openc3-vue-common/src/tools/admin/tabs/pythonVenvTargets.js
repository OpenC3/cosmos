/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
*/

// Keys of the /openc3-api/packages python response that are not plugin venvs:
// the UV download cache and the shared PYTHONUSERBASE folder
export const CACHED_VENV = 'cached'
export const SHARED_VENV = 'shared'
const NON_VENV_KEYS = new Set([CACHED_VENV, SHARED_VENV])

// Plugin venv names in the python response, sorted
export function pluginVenvNames(python) {
  return Object.keys(python ?? {})
    .filter((key) => !NON_VENV_KEYS.has(key))
    .sort((a, b) => a.localeCompare(b))
}

// Where an uploaded wheel can be installed. Empty when there are no plugin
// venvs, in which case the wheel goes to the shared folder without asking.
// Otherwise every plugin venv, then the shared folder, which is always a valid
// target even before it holds any packages.
export function wheelInstallTargets(python) {
  const venvs = pluginVenvNames(python)
  return venvs.length > 0 ? [...venvs, SHARED_VENV] : []
}

// PEP 503 canonical name, so "Foo_Bar", "foo.bar" and "foo-bar" compare equal
export function canonicalPackageName(name) {
  return name.replace(/[-_.]+/g, '-').toLowerCase()
}

const PACKAGE_EXTENSIONS = ['.whl', '.tar.gz', '.zip']

// Drops a browser's " (1)" duplicate suffix from before the extension. Plain
// string operations rather than a regex: /\s*\(\d+\)/ restarts its whitespace
// scan at every position, so a long run of spaces takes quadratic time.
function stripDuplicateSuffix(filename) {
  const lower = filename.toLowerCase()
  const ext = PACKAGE_EXTENSIONS.find((extension) => lower.endsWith(extension))
  if (!ext) return filename
  const stem = filename.slice(0, -ext.length)
  const open = stem.lastIndexOf('(')
  if (open < 0 || !stem.endsWith(')')) return filename
  if (!/^\d+$/.test(stem.slice(open + 1, -1))) return filename
  return stem.slice(0, open).trimEnd() + filename.slice(stem.length)
}

// [canonical name, version] of an uploaded wheel or sdist, or null when the
// file name is neither. Ignores a browser's " (1)" duplicate suffix.
export function parsePackageFilename(filename) {
  const clean = stripDuplicateSuffix(filename)
  // PEP 427: neither the name nor the version of a wheel contains '-'
  const match =
    clean.match(/^([^-]+)-([^-]+)-.+\.whl$/i) ??
    clean.match(/^(.+)-(\d[^-]*)\.(tar\.gz|zip)$/i)
  return match ? [canonicalPackageName(match[1]), match[2]] : null
}

// Uploads that name a package the system venv already has, as
// { file, name, version, systemVersion }. The system venv comes before the
// shared folder on PYTHONPATH, so a copy installed into shared is never
// imported: it can't upgrade or replace the system package.
// systemPackages is the /openc3-api/packages/system list of "name-version".
export function systemPackageConflicts(fileNames, systemPackages) {
  const system = new Map()
  for (const pkg of systemPackages ?? []) {
    const match = pkg.match(/^(.+?)-(\d.*)$/)
    system.set(canonicalPackageName(match ? match[1] : pkg), match?.[2])
  }
  return fileNames.flatMap((file) => {
    const parsed = parsePackageFilename(file)
    if (!parsed || !system.has(parsed[0])) return []
    const [name, version] = parsed
    return [{ file, name, version, systemVersion: system.get(name) }]
  })
}

// How the Packages tab handles an upload of +fileNames+:
// - open: whether to show the venv dialog. It asks when there is a real choice
//   (plugin venvs exist), or to warn that a wheel bound for the shared folder
//   can't upgrade a system package. Otherwise the upload goes straight to shared.
// - targets: the dialog's options; shared alone when there are no plugin venvs
// - selected: the preselected target, or null to make the user pick
// - conflicts: systemPackageConflicts for the uploaded Python packages
// - unchecked: the system package list isn't loaded (null), so the upload
//   couldn't be checked. That opens the dialog too: unknown isn't the same as
//   no conflicts.
export function uploadPlan(fileNames, python, systemPackages) {
  const wheels = fileNames.filter((name) => !name.endsWith('.gem'))
  const venvTargets = wheelInstallTargets(python)
  const conflicts = systemPackageConflicts(wheels, systemPackages)
  const unchecked = wheels.length > 0 && systemPackages == null
  const choice = venvTargets.length > 0
  return {
    open: wheels.length > 0 && (choice || conflicts.length > 0 || unchecked),
    targets: choice ? venvTargets : [SHARED_VENV],
    selected: choice ? null : SHARED_VENV,
    conflicts,
    unchecked,
  }
}

// The conflicts to warn about while +target+ is selected. Only the shared
// folder loses to the system venv; a plugin venv comes before it on PYTHONPATH.
export function conflictsForTarget(target, conflicts) {
  return target === SHARED_VENV ? conflicts : []
}

// The plugin param an upload sends for +target+. The shared folder is the
// install target when none is sent.
export function uploadPluginParam(target) {
  return target === SHARED_VENV ? null : target
}
