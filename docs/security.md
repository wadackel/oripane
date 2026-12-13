# Security design

What Oripane protects, where it keeps its keys, and what it leaves out of its logs. This is a
design document; the byte-level handshake is in [`protocol.md`](protocol.md), and reporting a
vulnerability is covered in [`SECURITY.md`](../SECURITY.md).

## Threat model

The Mac side holds the Screen Recording and Accessibility permissions, and a paired phone sees the
Mac's screen and clicks and types on it. The realistic concerns, in order:

1. **Anyone who can reach the Mac's port.** The host listens on every interface and advertises
   itself over Bonjour, so everyone on the LAN, on the tailnet, or on any network that routes to
   port 47800 can ask it to pair, though the app turns the request away unless the person at the
   Mac opened pairing in the last two minutes. None of them should get the screen or input without
   the person at the Mac agreeing.
2. **A machine in the middle at pairing time.** Pairing runs before there is any shared key, over
   the same network.
3. **The keys leaving the device.** A cloud backup of the phone, a transfer to a new phone, or a
   backup of the Mac would carry the pairing keys with it.
4. **A leak through logs.** A `host.log` or a `logcat` capture is shared far more casually than a
   key is.

Out of scope: other programs that run as the same macOS user (see "Same-user programs" below), a
rooted phone or one with an attacker holding it unlocked, and someone at the Mac itself, except
while the Mac's screen is hidden, where "Hiding the Mac's screen" below says what holds.

## Pairing

Pairing is a numeric comparison: the phone and the Mac each show a six-digit code derived from both
sides' fresh X25519 keys, and the person at the Mac is asked to approve only if the two match. The
phone commits to its key before it sees the host's, so a machine in the middle has to fix its own
keys before it can know which code they produce: it gets one guess per pairing, which matches with
a chance of one in a million. The derivation is in
[`protocol.md`](protocol.md#pairing-first-contact).

Only the Mac can approve, in the app's "Pair with a new phone?" dialog or on the terminal of
`tools/host run`. The phone only shows its code and waits; nothing on it can approve. The dialog
and the terminal guard against an approval nobody meant:

- **The app asks only while the owner has opened pairing.** A click at the Mac, on "Pair a New
  Phone…" in the menu or "Pair" in the Setup window's last step, opens a pairing window of two
  minutes; nothing opens it by itself. It closes once one phone is allowed, and the menu says it is
  open, counts down and can stop it early. Outside it the app refuses a request at its first message,
  before any key exchange, and shows nothing; the phone says to choose "Pair a New Phone…" on the
  Mac. When the window closes, requests still waiting behind the one on screen are refused the same
  way, so after the owner allows their phone no other request is put in front of them. A refused
  request leaves one line in the log (`pairing denied reason=closed`). A stranger can still ask
  during the two minutes the owner opened, and the guards below are what stand in the way then.
  The terminal of `tools/host run` asks at any time, since a person typing there is already at the
  Mac on purpose.
- **Allow works one second after the request appears**, and the terminal ignores an answer typed
  within a second of its question. A click or a `y` meant for the request before cannot approve
  this one.
- **Allow has no keyboard shortcut.** Return typed for another app, once the panel has been
  clicked, would otherwise approve a phone. Esc denies once the panel has been clicked.
- **The panel does not take the keyboard.** It opens in front without activating the app, so typing
  elsewhere stays there.
- **A denied address is refused for 30 seconds** without asking again, so a machine on the LAN
  cannot keep the question on the screen.
- **One question at a time.** Up to three more requests wait behind it, one per address; any more
  are refused without asking.
- **The phone's name is cleaned where it arrives.** Control characters and line separators are
  removed and the name is cut to 64 characters before it reaches the dialog, the terminal, the log
  and `pairings.json`; on the terminal the code is printed on its own line before the name, so a
  name cannot pose as the code. The name the phone sends is its model (`android.os.Build.MODEL`),
  not a name the owner gave it.
- **A phone that gives up withdraws its question.** An Allow after that reaches no one.

The `--auto-approve` option accepts every request without asking, at any time. It exists for the emulator and
the test host (`tools/testhost` passes it only with the synthetic test pattern, never with the
screen).

A pairing does not expire. "Unpair…" in the menu's "Paired Phones" deletes its key on the Mac and
disconnects the phone if it is connected; that phone has to pair again to come back, through the
pairing window like a new one. Phones already paired connect at any time. Removing a
Mac on the phone ("Remove from this phone") deletes only the phone's copy.

### What the phone trusts

The phone connects by address in two ways: an address typed into "Add a Mac", and a tile on Home
for a Mac found over Bonjour that is not saved yet. On each it pairs with whatever answers at that
address and approves the request. The comparison protects the Mac: a host that approves itself
becomes a new saved Mac on the phone, and the phone then streams that host's screen and sends it
what is typed. Comparing the code on the phone with the one on the Mac's dialog is what tells the
two apart.

Once saved, a Mac is known by its `hostId`, and a host has to prove the saved pairing key before
the phone streams from it. `hostId` is public (the Bonjour TXT record carries it), so a host that
claims a saved Mac's `hostId` may update that record only when it authenticated with that record's
key, or when it is the re-pairing of that record described next. A host that claims it otherwise
is refused, and the record keeps its key and its Tailscale addresses.

When a saved Mac answers `auth_unknown` (it no longer has the pairing), connecting from its saved
record (its tile on Home) stops there: the phone does not pair again on its own. Connecting by
address is different. If a saved Mac used that address, its key is tried first, and on
`auth_unknown` the phone pairs again; a host that then reports that saved Mac's `hostId` takes over
its record, key and Tailscale addresses included. A machine that gets a LAN address a saved Mac used
and announces itself over Bonjour without that Mac's `hostId` shows up as a Mac not saved yet, and
connecting to it leads there. The code comparison matters here as at first contact.

## Authentication and encryption

Every session starts with a fresh X25519 key exchange and mutual proof of the pairing key: each side
makes a new key pair for the connection, and the session key and both proofs are derived from the
pairing key and the result of that exchange together, bound to the phone's client id, both new
public keys and the protocol version. The host proves first, the phone checks that proof before
sending its own, and proofs are compared in constant time. From `auth_ok` on, every control
message and every media packet (video to the phone, pointer input and feedback to the Mac) is
sealed with AES-256-GCM. Each of the four directions has its own nonce space, and a media
packet's header is authenticated with it. The details are in [`protocol.md`](protocol.md#session-crypto).

- **Replays are dropped.** The host applies a media packet only when its sequence number is greater
  than the last one it accepted, and a control message decrypts only at its own position in the
  stream.
- **Media from anyone else is dropped.** The session id travels in the clear, so anyone on the path
  can send packets that carry it; they fail to decrypt and are dropped, counted in one log line a
  second at most.
- **A recorded session stays sealed if the pairing key leaks later.** The key exchange's private
  keys live only in memory for the length of the handshake, and without one of them the pairing key
  and everything sent in the clear do not give the session key. This holds for sessions recorded
  before an unpairing too.
- **The pairing key still lets its holder pose as either side.** Whoever has it (from
  `pairings.json`, a backup of it, or the phone's storage) can connect to the Mac as that phone,
  answer the phone as that Mac, or sit in the middle of a new session and read it. A key shared by
  both sides cannot prevent that. Unpairing on the Mac and removing the Mac on the phone delete the
  two copies of the key.
- **A phone and a Mac on different protocol versions refuse each other.** The version is named in
  what the proofs cover, so a session cannot be talked down to an older handshake, and there is no
  fallback to one: the Mac answers `version_mismatch` before any pairing dialog, and the phone asks
  for both to be updated.
- **Before `auth_ok` the control channel is plain JSON.** It carries the pairing messages, the
  phone's client id and name, the proofs and the public keys of the key exchange; none of them
  reveals a key.
- **A connection that has not authenticated is held briefly.** It has 10 seconds to finish the
  handshake, not counting the time a pairing question waits for the person at the Mac; its messages
  may be at most 4 KiB, against 1 MiB after authentication; and the host takes at most 8 such
  connections at once and closes any more as they arrive. Each of these logs one line
  (`control handshake_timeout`, `control frame_too_large`, `control connection_refused`). The
  limits bound what a stranger can make the host hold, not who gets in: anyone who reaches the port
  can keep the 8 places full, and a paired phone cannot connect while they do. The exact rules are
  in [`protocol.md`](protocol.md#control-framing).

## What a paired phone can do

A paired phone can do, through Oripane, what the person at the Mac can do with a mouse and a
keyboard:

- **See the screen.** In Extend, the virtual display the session adds; in Mirror, the Mac's main
  display; in Match, the main display, which then mirrors a display shaped like the phone. Whatever
  is on that display is streamed, the cursor included.
- **Click, drag, scroll and right-click** on the streamed display.
- **Press any key, with any modifiers, and type text.** Keys and text go to whichever app has the
  keyboard focus, on any display.
- **Run the Mac actions by name**: Mission Control, App Exposé, Spaces, Show desktop, Apps,
  Launcher, Screenshot, Lock screen, Previous app, volume, playback and brightness. The host knows
  this list and ignores any other name; the phone cannot name an app or a command to run.
- **Read the text on the Mac's clipboard when it asks.** Copy to phone presses ⌘C on the Mac and
  sends back the plain text the clipboard then holds: what was just selected, or, with nothing
  selected, whatever was copied last, in any app. The host sends it only in answer to the phone's
  request, never on its own, and never text a password manager marked as concealed
  (`org.nspasteboard.ConcealedType`; text read up to 50 ms before the mark lands is thrown away and
  read again, but a mark that comes later than that is too late), anything that is not plain text,
  or more than 128 KiB. A password copied by an app that does not mark it is sent like any other
  text. The phone writes to its own clipboard only in
  answer to a request it made. A host streaming the test pattern (`--source test`), which may pair
  without asking, reads a pasteboard of its own (`oripane-test`, or the one `ORIPANE_PASTEBOARD`
  names), never the Mac's clipboard.
- **Change the display**: add a virtual display (Extend and Match), and in Match rearrange the Mac's
  own screen until the session ends.
- **Keep the Mac's display on.** For as long as a session lasts, the host keeps the display from
  turning off, so the screen lock that follows display sleep does not start. The phone app disconnects
  a minute after it goes to the background; from then on the Mac's own sleep and lock settings apply,
  unless the screen is hidden.
- **Hide the Mac's screen, and keep it unlocked while hidden.** See "Hiding the Mac's screen" below.
- **Take the session over.** One phone streams at a time; a second paired phone that connects
  replaces the first, which is told not to reconnect.

Without the Accessibility permission, or with `--dry-run-input`, input is logged and never reaches
the Mac; Copy to phone then presses no ⌘C, but still sends what the clipboard holds. The protocol
carries no files or audio, and clipboard text only as above, but through the screen and the
keyboard a paired phone can do anything the logged-in user can, such as open Terminal and run a
command.

## Hiding the Mac's screen

"Hide the Mac's Screen" in the Mac's menu bar, or the switch in the phone's menu during a session,
covers every display someone at the Mac can see with a dark notice, so the desktop is not on show
while the phone uses it from away. The Mac stays logged in and unlocked the whole time: the notice
hides the screen, it does not lock it. While hidden, the host keeps the display from turning off,
session or not, so the lock that follows display sleep never starts.

- **Only a person at the Mac or the phone ends it.** The phone's switch turns it off. A key press
  or a click on the Mac's own keyboard or mouse locks the Mac at once with macOS's Lock Screen, and
  hiding ends behind the lock screen. The key or click that locks it is held back from the app
  under the notice, and so is anything pressed in the moment before the lock. Moving the mouse
  alone, or scrolling, does not lock. Input from the phone never counts: the host tells it apart
  by the process that posted the event, so a key or a click another program on the Mac posts into
  the system's input stream (a remote-control app, an automation) locks it like the hardware does.
  One that hands its keys to a single app, or posts them where that stream reaches the session, is
  not seen.
- **Behind Secure Event Input the key gets through first.** While a password field or Terminal's
  Secure Keyboard Entry has the keyboard, macOS shows no program the keys, so none can be held
  back. Every 0.2 seconds the host also compares, for each kind of key and click, how many the
  Mac's input system has counted with how many it posted for the phone; any more locks the Mac the
  same way. It starts counting a kind at the first check that finds the phone has sent none of
  that kind since the latest of hiding starting, a failed lock, or the check before; a key pressed
  before then is not counted. Every key pressed until the lock screen is up reaches the app.
  Whether the Mac's own keyboard still moves these counts behind Secure Event Input has not been
  checked on a Mac.
- **A lock that does not take keeps the screen hidden.** The lock function is private API. The host
  waits up to three seconds for the session to report the screen locked; until then, and for good
  when it is not, the notice stays up and keys and clicks stay held back from the tap, and the next
  one tries again (`hide lock_failed` in the log). Behind Secure Event Input, keys get through
  during every attempt. After a lock attempt, macOS's screen-unlocked notification ends hiding
  (`hide off by=unlock`), so a lock that took without the session saying so does not keep out
  whoever unlocked it. Any program on the Mac can post that notification: with a lock function that
  does nothing, a program that first trips a lock could end hiding this way.
- **Some ways in are not watched.** Moving the pointer into a hot corner, a trackpad gesture such
  as Mission Control's, Siri or Voice Control, and the Touch Bar's buttons do not lock. Whether what
  the first two open draws above the notice has not been checked on a Mac.
- **The notice says nothing of the phone.** It says Oripane is hiding the screen and that a key or
  a click locks the Mac. It does not name the phone and shows nothing of the desktop. The pointer
  stays visible on it, because the phone's stream shows the same pointer.
- **The phone hears why.** After a lock at the Mac, the next session's phone is told once that a
  key or a click at the Mac locked it.
- **It cannot start unwatched.** Without the Accessibility permission the host cannot watch the
  keyboard and mouse, and without macOS's lock function it could not lock: either way it refuses
  to hide, the menu item is off, and the phone's switch is greyed out.
- **Quitting while hidden locks first**, whatever asks it to quit (the menu, `tools/app quit`, an
  update, logout), and the notice stays up for a second after the lock so the desktop does not
  show before the lock screen. A lock that does not take at quit leaves the record below in place.
- **A crash leaves the desktop on show until the next launch.** The notice is a window of the
  host's and goes with it. While hidden, the host keeps a record (`hidden.json` in its state
  directory, with the Mac's boot session and the host's process id and start time), and the next
  launch locks the Mac if the Mac has not restarted since; after a restart the login window has
  already been passed, and the launch neither locks nor hides. A host refuses to hide when it
  cannot write the record, when another running host's record is there, and while the lock a
  record called for has not taken. A launch leaves alone a record whose host is still running, and
  keeps the record until its lock takes. Between the crash and that launch, which nothing starts by itself, the unlocked
  desktop is on the Mac's screen for anyone there.
- **A display that appears while hidden** is covered within 0.3 seconds; the notice waits for the
  stream to leave it out first, so the phone does not see the notice instead of the desktop.
- **A host streaming the test pattern fakes it** (`--source test`, or `ORIPANE_FAKE_HIDE=1`, which
  `tools/testhost` sets): it logs each lock instead of locking, draws the notice only on the
  virtual displays it created itself, and lets every key and click through. Its record is
  `hidden-fake.json`, so it never replaces or removes a real host's. `ORIPANE_FAKE_HIDE=0` makes
  it real.

## Where the keys live

### On the Mac

The host's state directory is `~/Library/Application Support/oripane` (or `ORIPANE_STATE_DIR`),
created with mode 0700. It holds:

- `pairings.json` (0600): each paired phone's id, name, pairing key and dates, as plain JSON. It is
  not in the Keychain. It is excluded from backups, so Time Machine leaves the keys out: a copy of
  them would work as a remote-control credential for this Mac. The host writes each new version
  already marked, and marks a file left from before the mark existed when it starts. A backup made
  before the mark was set still holds the keys it had then, and a backup tool or a move to a new
  Mac that ignores the mark copies them.
- `host.json` (0600): the host's lasting `hostId`, which is public.

The log, `~/Library/Logs/Oripane/host.log`, is 0600 too, and moves to `host.log.1` past 10 MB.

### On the phone

Each saved Mac's pairing key sits with its record in the app's private shared preferences, readable
only by the app. It is not encrypted with the Android Keystore: the private storage is what keeps
it. It never leaves that storage:

- `android:allowBackup="false"` stops the cloud backup and `adb backup`.
- `data_extraction_rules.xml` excludes every domain from both the cloud backup and the device
  transfer, since `allowBackup="false"` alone does not stop a transfer to a new phone on
  Android 12 and later.

A new phone therefore starts with no saved Macs and pairs again.

The release APK is signed with the debug key of the machine that built it. Anyone who has that
machine's `~/.android/debug.keystore` can build an update the phone accepts over the installed app,
and that update reads the pairing keys.

## Same-user programs

macOS knows the app that the Screen Recording and Accessibility permissions were granted to by its
code signature. Oripane does not defend against other programs that run as the same user, and two paths
let one of them use Oripane's permissions:

- **The signing key.** `tools/app install` signs with a self-signed certificate, "Oripane Signing",
  in a keychain of its own, `~/Library/Keychains/oripane-signing.keychain-db`. The keychain's
  password is in `~/Library/Application Support/oripane-signing/password` (mode 0600, in a 0700
  folder), so an install signs without asking. Any program running as you can read that password,
  sign itself as Oripane, and get the Screen Recording and Accessibility permissions you gave
  Oripane. To remove the key, delete that folder and the keychain; the next install creates a new
  certificate, and the permissions have to be granted again. With `ORIPANE_SIGN_IDENTITY` set,
  `tools/app install` signs with that certificate instead and creates neither the keychain nor the
  password file.
- **The pairing keys.** `pairings.json` is readable by any program running as you. With a key from
  it, a program can connect to the host as that phone, from this Mac, and get the screen and input
  without asking anyone.

Library injection is closed: `tools/app install` signs the app with the hardened runtime
(`codesign -dv` shows `flags=0x10000(runtime)`), so macOS ignores `DYLD_INSERT_LIBRARIES` and
will not load another program's library into Oripane to run with its permissions. The hardened
runtime does not change the designated requirement the permissions are tied to. A host run from a
terminal (`tools/host run`) is not signed this way, but there the permissions belong to the
terminal, not to Oripane.

## What is not logged

Both sides log one `event key=value` line per event, the host to `host.log` and stderr, the phone
to `logcat`. The lines are meant to be shared in a bug report, so they leave out what could spell
a secret or retrace what was done:

- **No keys and no text.** A key logs whether it went down and how many modifiers came with it, not
  which key; typed text logs its length. On the phone the soft keyboard logs the length of what it
  sent or dropped. Two lines do name a key. The host logs the Android key code of a key it has no
  Mac key for (`input key_unmapped`) and drops the key: the numeric keypad of a physical keyboard
  is one, so digits typed on it reach the log one by one and never reach the Mac. The phone logs
  the key code and modifiers of a custom shortcut sent from the radial menu or a gesture. Copy to
  phone logs, on both sides, the length of the text it sent or why it sent none, never the text.
- **No pointer path.** Pointer moves and scrolls are counted in the periodic `stats` line rather
  than logged one by one; clicks log their click count, not where they landed. When input does not
  reach the Mac, with `--dry-run-input` or while the Accessibility permission is missing, the host
  logs each event instead, with its position on the display: until Accessibility is granted, the
  log holds where every tap landed.
- **No keys or proofs.** No pairing key, session key, key of the per-session exchange (public or
  private), its result, or proof is written to a log. A version mismatch logs the two version
  numbers.
- **No video.** Frames are logged by their size and timing.

They do record, so that a connection can be followed: addresses on both ends, the phone's model
name, the Mac's computer name, the names of Macs found over Bonjour, the six-digit pairing code
(useful only during the pairing it belongs to), and the names of the Mac actions.

Text from the other side is not escaped everywhere. The host cleans a phone's name where it
arrives, and before authentication an unexpected message reaches the log escaped, inside a
`control protocol_error` line. After authentication, strings the phone sends (an unknown message
type, an unknown action name, the display mode) are logged as received, line breaks included; so,
on the phone, are the Mac's name and the names of services found over Bonjour, which anyone on the
LAN can announce. A log line that holds such text is not proof of what happened.

## Test hooks

The phone's app reads launch extras (`--es host`, `--ez connect`, `--es set`, `--es seed`,
`--ei port` and others, listed in `MainActivity.onCreate`) so that `tools/emu` can drive it. Only
the debug build, which `tools/emu` installs, reads them. Its launcher activity is exported, so on a
phone with the debug build another app can start it connected to the most recently used saved Mac
or to an address it chooses, and change its settings. Every pairing that leads to still needs the
person at the host to approve it, with the code shown on the phone.

The release build, which `tools/phone install` puts on the phone, ignores the extras and opens as
if started from the launcher: another app on the phone can still start it, and that connects to
nothing and changes no setting. A start that clears the running activity away
(`FLAG_ACTIVITY_CLEAR_TASK`, or `FLAG_ACTIVITY_CLEAR_TOP` without `FLAG_ACTIVITY_SINGLE_TOP`) does
end a running session, though: the activity holding it is destroyed, which disconnects, and a new
one opens on Home. On the Mac that ends the session as if the phone had left. A plain start of an
app already in front goes to the running activity and leaves its session alone.
