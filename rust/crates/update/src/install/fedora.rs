//! The package for Fedora, installed by `dnf` after the system has asked for the password.

use crate::{File, Release, Result, UpdateError, Version};
use model::app::APP_ID;
use std::{
    env, fs,
    path::{Path, PathBuf},
    process::{Command, Stdio},
};

/// Where the package puts the app.
pub const PROGRAM: &str = "/usr/bin/previewplusplus";
/// Something else that only the package brings along.
const LICENSES: &str = "/usr/share/licenses/previewplusplus";
/// Exists on systems that are replaced as a whole, such as Silverblue. `dnf` changes nothing there.
const IMAGE_BASED: &str = "/run/ostree-booted";
/// What `pkexec` answers when the window that asks for the password was closed.
const DISMISSED: i32 = 126;

#[derive(Clone, Debug)]
pub struct Fedora {
    /// Such as 45.
    pub version: u32,
    pub is_image_based: bool,
    /// The app's folder for files that it can do without.
    pub cache: PathBuf,
    pub pkexec: PathBuf,
    pub dnf: PathBuf,
    pub program: PathBuf,
}

impl Fedora {
    /// `None` if the running app is not the one from the package.
    pub(super) fn here(cache: PathBuf) -> Option<Self> {
        let program = env::current_exe().ok()?;
        let system = fs::read_to_string("/etc/os-release").ok()?;
        Self::detect(&program, &system, |path| Path::new(path).exists(), cache)
    }

    fn detect(program: &Path, system: &str, exists: impl Fn(&str) -> bool, cache: PathBuf) -> Option<Self> {
        let value = |name: &str| {
            let line = system.lines().find_map(|line| line.strip_prefix(name)?.strip_prefix('='));
            line.map(|value| value.trim_matches('"'))
        };
        if program != Path::new(PROGRAM) || value("ID") != Some("fedora") || !exists(LICENSES) {
            return None;
        }
        Some(Self {
            version: value("VERSION_ID")?.parse().ok()?,
            is_image_based: exists(IMAGE_BASED),
            cache,
            pkexec: "/usr/bin/pkexec".into(),
            dnf: "/usr/bin/dnf".into(),
            program: PROGRAM.into(),
        })
    }

    /// The package for this version of Fedora, or else for the one before. A package for a later
    /// Fedora would need libraries that are not here yet.
    pub(super) fn package<'a>(&self, release: &'a Release) -> Option<&'a File> {
        let packages = release.files.iter().filter_map(|file| Some((made_for(file, release.version)?, file)));
        let fitting = packages.filter(|(version, _)| *version <= self.version);
        fitting.max_by_key(|(version, _)| *version).map(|(_, file)| file)
    }

    pub(super) fn why_by_hand(&self, release: &Release) -> Option<String> {
        if self.is_image_based {
            return Some("This Fedora is updated as a whole, with rpm-ostree.".into());
        }
        if !self.pkexec.exists() {
            return Some("The program “pkexec”, which asks for your password, is missing.".into());
        }
        let has_checksum = self.package(release).is_some_and(|file| file.sha256.is_some());
        (!has_checksum).then(|| UpdateError::NoChecksum.to_string())
    }

    /// Returns once the package is installed. The running app is not disturbed, because the
    /// system keeps the old files for as long as they are in use.
    pub fn install(&self, package: &Path, version: Version) -> Result<()> {
        // Into a file, not a pipe: if the app is closed now, dnf must be able to go on writing.
        let log = package.with_extension("log");
        let output = fs::File::create(&log)?;
        let mut command = Command::new(&self.pkexec);
        // Without a desktop to ask for the password, it would wait at a terminal nobody looks at.
        command.arg("--disable-internal-agent").arg(&self.dnf).args(["install", "-y"]).arg(package);
        command.stdin(Stdio::null()).stdout(output.try_clone()?).stderr(output);
        // Ctrl+C in the terminal that started the app must not reach dnf either.
        #[cfg(unix)]
        std::os::unix::process::CommandExt::process_group(&mut command, 0);
        let status = command.status()?;
        if status.code() == Some(DISMISSED) {
            return Err(UpdateError::NoPassword);
        }
        if !status.success() {
            return Err(UpdateError::Refused(reason(&fs::read_to_string(log).unwrap_or_default())));
        }
        if self.installed_version() == Some(version) { Ok(()) } else { Err(UpdateError::StillOld) }
    }

    /// What the program on the disk says, which after an update is not the running one.
    fn installed_version(&self) -> Option<Version> {
        let output = Command::new(&self.program).arg("--version").stdin(Stdio::null()).output().ok()?;
        String::from_utf8(output.stdout).ok()?.split_whitespace().last()?.parse().ok()
    }
}

/// The Fedora version in a name such as `previewplusplus-0.3.0-1.fc45.x86_64.rpm`.
fn made_for(file: &File, version: Version) -> Option<u32> {
    let rest = file.name.strip_prefix(&format!("{APP_ID}-{version}-"))?;
    let build = rest.strip_suffix(&format!(".{}.rpm", env::consts::ARCH))?;
    build.rsplit_once(".fc")?.1.parse().ok()
}

/// The line of dnf's output that says what went wrong. The details are in a list below the error.
fn reason(log: &str) -> String {
    let lines = || log.lines().map(str::trim).filter(|line| !line.is_empty());
    let mentions = |word: &str| lines().find(|line| line.contains(word));
    let line = mentions("nothing provides")
        .or_else(|| lines().find(|line| line.starts_with("- ")))
        .or_else(|| ["Problem", "rror", "ailed"].into_iter().find_map(mentions))
        .or_else(|| lines().next_back());
    line.unwrap_or("It gave no reason.").trim_start_matches("- ").to_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    const SYSTEM: &str = "NAME=\"Fedora Linux\"\nID=fedora\nVERSION_ID=45\n";

    fn detect(program: &str, system: &str, existing: &[&str]) -> Option<Fedora> {
        Fedora::detect(Path::new(program), system, |path| existing.contains(&path), "/cache".into())
    }

    fn release(names: &[&str]) -> Release {
        let file = |name: &&str| File { name: (*name).into(), url: String::new(), size: 1, sha256: Some("00".into()) };
        Release { version: Version(0, 3, 0), files: names.iter().map(file).collect() }
    }

    #[test]
    fn only_the_installed_package_updates_itself() {
        let fedora = detect(PROGRAM, SYSTEM, &[LICENSES]).unwrap();
        assert_eq!((fedora.version, fedora.is_image_based), (45, false));
        assert!(detect("/home/me/target/debug/previewplusplus", SYSTEM, &[LICENSES]).is_none(), "built here");
        assert!(detect(PROGRAM, SYSTEM, &[]).is_none(), "copied there by hand");
        let ubuntu = "ID=ubuntu\nID_LIKE=debian\nVERSION_ID=\"26.04\"";
        assert!(detect(PROGRAM, ubuntu, &[LICENSES]).is_none(), "another system");
    }

    #[test]
    fn systems_that_dnf_cannot_change_are_told_apart() {
        let fedora = detect(PROGRAM, SYSTEM, &[LICENSES, IMAGE_BASED]).unwrap();
        assert!(fedora.why_by_hand(&release(&[])).unwrap().contains("rpm-ostree"));
    }

    #[test]
    fn the_package_for_this_fedora_and_processor_is_chosen() {
        let arch = env::consts::ARCH;
        let name = |fedora: u32| format!("previewplusplus-0.3.0-1.fc{fedora}.{arch}.rpm");
        let fedora = detect(PROGRAM, SYSTEM, &[LICENSES]).unwrap();
        let chosen = |names: &[&str]| fedora.package(&release(names)).map(|file| file.name.clone());

        assert_eq!(chosen(&[&name(44), &name(46), &name(45), "SHA256SUMS"]), Some(name(45)));
        assert_eq!(chosen(&[&name(43), &name(44)]), Some(name(44)), "an older one runs too");
        assert_eq!(chosen(&[&name(46)]), None, "a later one does not");
        for other in ["previewplusplus-0.3.0-1.fc45.s390x.rpm", "previewplusplus-0.3.0-1.fc45.src.rpm", "Preview++.dmg"]
        {
            assert_eq!(chosen(&[other]), None, "{other}");
        }
        let earlier = format!("previewplusplus-0.2.0-1.fc45.{arch}.rpm");
        assert_eq!(chosen(&[&earlier]), None, "named after another version");
    }

    #[test]
    fn the_newest_release_with_a_package_wins() {
        let install = crate::Install::Fedora(detect(PROGRAM, SYSTEM, &[LICENSES]).unwrap());
        let with_package = release(&[&format!("previewplusplus-0.3.0-1.fc45.{}.rpm", env::consts::ARCH)]);
        let without = Release { version: Version(0, 4, 0), files: Vec::new() };
        assert_eq!(install.newest(vec![without, with_package.clone()]), Some(with_package));
    }

    #[test]
    fn a_package_without_a_checksum_is_left_to_the_user() {
        let mut fedora = detect(PROGRAM, SYSTEM, &[LICENSES]).unwrap();
        fedora.pkexec = "/".into();
        let mut release = release(&[&format!("previewplusplus-0.3.0-1.fc45.{}.rpm", env::consts::ARCH)]);
        assert_eq!(fedora.why_by_hand(&release), None);
        release.files[0].sha256 = None;
        assert!(fedora.why_by_hand(&release).unwrap().contains("checksum"));
        fedora.pkexec = "/does/not/exist".into();
        assert!(fedora.why_by_hand(&release).unwrap().contains("pkexec"));
    }

    #[test]
    fn the_reason_is_found_in_what_dnf_says() {
        let log = "Updating and loading repositories:\nFailed to resolve the transaction:\nProblem: conflicting requests\n  - nothing provides libnew.so needed by previewplusplus\nYou can try to add to command line:\n";
        assert_eq!(reason(log), "nothing provides libnew.so needed by previewplusplus");
        let log = "Running transaction\nTransaction failed: Rpm transaction failed.\nWarning: skipped OpenPGP checks for 1 package from repository: @commandline\n  - package previewplusplus-0.3.0-1.fc45.x86_64 does not verify: Payload SHA256 ALT digest: BAD\n";
        assert_eq!(
            reason(log),
            "package previewplusplus-0.3.0-1.fc45.x86_64 does not verify: Payload SHA256 ALT digest: BAD"
        );
        assert_eq!(reason("one\ntwo\n\n"), "two");
        assert_eq!(reason(""), "It gave no reason.");
    }

    #[cfg(unix)]
    mod installing {
        use super::*;

        /// Runs the installation with small scripts in place of the system's programs.
        fn install(pkexec: &str, version_afterwards: &str) -> (Result<()>, String) {
            let temp = tempfile::tempdir().unwrap();
            // Written by another process. A file that this one had open for writing could not be
            // started while a different test is just starting something.
            let script = |name: &str, text: &str| {
                let path = temp.path().join(name);
                let write = "printf '#!/bin/sh\\n%s\\n' \"$1\" > \"$0\" && chmod +x \"$0\"";
                assert!(Command::new("sh").arg("-c").arg(write).arg(&path).arg(text).status().unwrap().success());
                path
            };
            let mut fedora = detect(PROGRAM, SYSTEM, &[LICENSES]).unwrap();
            fedora.pkexec = script("pkexec", pkexec);
            fedora.dnf = script("dnf", &format!("echo \"$@\" > {}/said; echo installed", temp.path().display()));
            fedora.program = script("program", &format!("echo previewplusplus {version_afterwards}"));
            let package = temp.path().join("app.rpm");
            let result = fedora.install(&package, Version(0, 3, 0));
            let said = fs::read_to_string(temp.path().join("said")).unwrap_or_default();
            (result, said.replace(temp.path().to_str().unwrap(), ""))
        }

        #[test]
        fn dnf_gets_the_package_and_the_result_is_checked() {
            let run_the_rest = "[ \"$1\" = --disable-internal-agent ] && shift && exec \"$@\"";
            let (result, said) = install(run_the_rest, "0.3.0");
            result.unwrap();
            assert_eq!(said, "install -y /app.rpm\n");
            assert!(matches!(install(run_the_rest, "0.2.0").0, Err(UpdateError::StillOld)));
        }

        #[test]
        fn failures_say_what_happened() {
            assert!(matches!(install("exit 126", "0.2.0").0, Err(UpdateError::NoPassword)));
            let (result, said) = install("echo 'Error: no agent' >&2; exit 127", "0.2.0");
            assert_eq!(result.unwrap_err().to_string(), "The system did not install it: Error: no agent");
            assert_eq!(said, "", "dnf was not started");
        }
    }
}
