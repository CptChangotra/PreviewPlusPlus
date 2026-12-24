//! Which program has the terminal.

use portable_pty::MasterPty;

#[cfg(target_os = "linux")]
pub fn command(terminal: &dyn MasterPty, shell: Option<u32>) -> Option<String> {
    let leader = u32::try_from(terminal.process_group_leader()?).ok()?;
    if Some(leader) == shell {
        return None;
    }
    let name = std::fs::read_to_string(format!("/proc/{leader}/comm")).ok()?;
    Some(name.trim_end().to_owned())
}

/// Nobody can tell here, so closing a terminal does not ask.
#[cfg(not(target_os = "linux"))]
pub fn command(_: &dyn MasterPty, _: Option<u32>) -> Option<String> {
    None
}
