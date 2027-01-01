// Remap the RG35XX SP built-in gamepad buttons to keyboard keys.
//
// The "H700 Gamepad" evdev device reports BTN_* codes, which cannot travel
// the Wayland keyboard path (no keysym, keycode > 255), so ordinary apps
// never see them. This daemon reads the joypad device without grabbing it
// (SDL games keep receiving the gamepad) and re-emits plain KEY_* codes on
// a uinput virtual keyboard.

use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::mem::size_of;
use std::os::unix::io::{AsRawFd, RawFd};
use std::path::{Path, PathBuf};
use std::time::Duration;

use anyhow::{Context, Result, bail};

/// Remap RG35XX SP gamepad buttons to keyboard keys via uinput.
#[derive(argh::FromArgs)]
struct Args {
    /// evdev device name to remap
    #[argh(positional)]
    device: Option<String>,
}

const EV_SYN: libc::c_ushort = 0x00;
const EV_KEY: libc::c_ushort = 0x01;
const SYN_REPORT: libc::c_ushort = 0x00;
const BUS_USB: libc::c_ushort = 0x03;

// evdev codes reported by the joypad (see the rg35xx-2024 device tree).
// The device tree's X/Y labels are swapped relative to the SP's silkscreen:
// the button printed X emits BTN_WEST and the one printed Y emits BTN_NORTH.
const BTN_SOUTH: u16 = 0x130; // B
const BTN_EAST: u16 = 0x131; // A
const BTN_NORTH: u16 = 0x133; // Y
const BTN_WEST: u16 = 0x134; // X
const BTN_TL: u16 = 0x136; // L1
const BTN_TR: u16 = 0x137; // R1
const BTN_TL2: u16 = 0x138; // L2
const BTN_TR2: u16 = 0x139; // R2
const BTN_SELECT: u16 = 0x13a;
const BTN_START: u16 = 0x13b;
const BTN_MODE: u16 = 0x13c; // F
const BTN_DPAD_UP: u16 = 0x220;
const BTN_DPAD_DOWN: u16 = 0x221;
const BTN_DPAD_LEFT: u16 = 0x222;
const BTN_DPAD_RIGHT: u16 = 0x223;

const KEY_ESC: u16 = 1;
const KEY_BACKSPACE: u16 = 14;
const KEY_ENTER: u16 = 28;
const KEY_LEFTCTRL: u16 = 29;
const KEY_LEFTSHIFT: u16 = 42;
const KEY_SPACE: u16 = 57;
const KEY_F1: u16 = 59;
const KEY_F2: u16 = 60;
const KEY_HOME: u16 = 102;
const KEY_END: u16 = 107;
const KEY_UP: u16 = 103;
const KEY_LEFT: u16 = 105;
const KEY_RIGHT: u16 = 106;
const KEY_DOWN: u16 = 108;
const KEY_LEFTMETA: u16 = 125;

const MAP: &[(u16, u16)] = &[
    (BTN_EAST, KEY_ENTER), // A
    (BTN_SOUTH, KEY_ESC), // B
    (BTN_NORTH, KEY_SPACE), // Y
    (BTN_WEST, KEY_BACKSPACE), // X
    (BTN_MODE, KEY_LEFTMETA), // F -> Mod
    (BTN_SELECT, KEY_F1),
    (BTN_START, KEY_F2),
    (BTN_TL, KEY_LEFTCTRL), // L1
    (BTN_TL2, KEY_HOME), // L2
    (BTN_TR, KEY_LEFTSHIFT), // R1
    (BTN_TR2, KEY_END), // R2
    (BTN_DPAD_UP, KEY_UP),
    (BTN_DPAD_DOWN, KEY_DOWN),
    (BTN_DPAD_LEFT, KEY_LEFT),
    (BTN_DPAD_RIGHT, KEY_RIGHT),
];

const UI_DEV_CREATE: libc::Ioctl = libc::_IO(b'U' as u32, 1);
const UI_DEV_SETUP: libc::Ioctl = libc::_IOW::<libc::uinput_setup>(b'U' as u32, 3);
const UI_SET_EVBIT: libc::Ioctl = libc::_IOW::<libc::c_int>(b'U' as u32, 100);
const UI_SET_KEYBIT: libc::Ioctl = libc::_IOW::<libc::c_int>(b'U' as u32, 101);
// EVIOCGNAME(len) = _IOC(_IOC_READ, 'E', 0x06, len); size matches the buffer.
const EVIOCGNAME: libc::Ioctl = libc::_IOR::<[libc::c_char; 256]>(b'E' as u32, 0x06);

const DEV_NAME: &[u8] = b"rg35xxsp-keymap";

fn ioctl(what: &str, fd: RawFd, request: libc::Ioctl, arg: usize) -> Result<()> {
    let ret = unsafe { libc::ioctl(fd, request, arg) };
    if ret < 0 {
        bail!("{what}: {}", io::Error::last_os_error());
    }
    Ok(())
}

fn device_name(path: &Path) -> Option<String> {
    let file = File::open(path).ok()?;
    let mut buf = [0u8; 256];
    ioctl("EVIOCGNAME", file.as_raw_fd(), EVIOCGNAME, buf.as_mut_ptr() as usize).ok()?;
    let end = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
    Some(String::from_utf8_lossy(&buf[..end]).into_owned())
}

fn find_device(name: &str) -> Option<PathBuf> {
    let mut paths: Vec<PathBuf> = fs::read_dir("/dev/input")
        .ok()?
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| {
            p.file_name()
                .and_then(|f| f.to_str())
                .is_some_and(|f| f.starts_with("event"))
        })
        .collect();
    paths.sort();
    paths.into_iter().find(|p| device_name(p).as_deref() == Some(name))
}

fn open_uinput() -> Result<File> {
    let ui = OpenOptions::new()
        .write(true)
        .open("/dev/uinput")
        .context("opening /dev/uinput (CONFIG_INPUT_UINPUT?)")?;
    let fd = ui.as_raw_fd();
    ioctl("UI_SET_EVBIT", fd, UI_SET_EVBIT, EV_KEY as usize)?;
    for &(_, key) in MAP {
        ioctl("UI_SET_KEYBIT", fd, UI_SET_KEYBIT, key as usize)?;
    }
    let mut name = [0 as libc::c_char; libc::UINPUT_MAX_NAME_SIZE];
    for (slot, &byte) in name.iter_mut().zip(DEV_NAME) {
        *slot = byte as libc::c_char;
    }
    let setup = libc::uinput_setup {
        id: libc::input_id {
            bustype: BUS_USB,
            vendor: 0x1234,
            product: 0x5678,
            version: 1,
        },
        name,
        ff_effects_max: 0,
    };
    ioctl(
        "UI_DEV_SETUP",
        fd,
        UI_DEV_SETUP,
        &setup as *const libc::uinput_setup as usize,
    )?;
    ioctl("UI_DEV_CREATE", fd, UI_DEV_CREATE, 0)?;
    Ok(ui)
}

fn send(out: &mut File, ev: &libc::input_event) -> Result<()> {
    let bytes: &[u8] = unsafe {
        std::slice::from_raw_parts(
            (ev as *const libc::input_event).cast::<u8>(),
            size_of::<libc::input_event>(),
        )
    };
    out.write_all(bytes).context("writing the uinput device")?;
    Ok(())
}

fn event(ev_type: libc::c_ushort, code: libc::c_ushort, value: libc::c_int) -> libc::input_event {
    libc::input_event {
        time: libc::timeval { tv_sec: 0, tv_usec: 0 },
        type_: ev_type,
        code,
        value,
    }
}

fn main() -> Result<()> {
    let args: Args = argh::from_env();
    let src_name = args.device.unwrap_or_else(|| "H700 Gamepad".to_string());

    // The joypad module may load after this service; wait for the device.
    let mut warned = false;
    let path = loop {
        if let Some(p) = find_device(&src_name) {
            break p;
        }
        if !warned {
            eprintln!("waiting for '{src_name}'...");
            warned = true;
        }
        std::thread::sleep(Duration::from_secs(1));
    };
    eprintln!("remapping {path:?} -> uinput keyboard");

    let mut src = File::open(&path).with_context(|| format!("opening {path:?}"))?;
    let mut ui = open_uinput()?;

    let mut buf = [0u8; size_of::<libc::input_event>()];
    loop {
        // Any read error means the device went away; exit so systemd can
        // restart us and rescan.
        src.read_exact(&mut buf).context("reading the joypad device")?;
        let ev: libc::input_event =
            unsafe { std::ptr::read_unaligned(buf.as_ptr().cast::<libc::input_event>()) };
        if ev.type_ != EV_KEY {
            continue;
        }
        let Some(&(_, key)) = MAP.iter().find(|(btn, _)| *btn == ev.code) else {
            continue;
        };
        send(&mut ui, &event(EV_KEY, key, ev.value))?;
        send(&mut ui, &event(EV_SYN, SYN_REPORT, 0))?;
    }
}
