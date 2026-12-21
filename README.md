<div align="center">

<img src="docs/icon.webp" width="112" alt="Volt's icon">

<h1>Volt</h1>

<p><b>A battery icon that shows if your Mac is really charging.</b><br>
A bolt while the battery fills up. A plug while your Mac runs on the charger and the battery rests.</p>

<p><a href="https://github.com/0xPjus/volt/releases/latest/download/Volt.dmg"><img src="docs/download.webp" width="338" alt="Download Volt for macOS 14 or newer"></a></p>

<p>
<img src="docs/vibecoded.webp" height="34" alt="Vibecoded with Claude">
<img src="docs/free.webp" height="34" alt="Free and open source">
<img src="docs/mac.webp" height="34" alt="Works on Apple silicon and Intel">
</p>

<img src="docs/hero.webp" width="100%" alt="Volt's icon in the menu bar: a bolt while charging, a plug while plugged in, and no symbol on battery">

</div>

> [!NOTE]
> **Volt is 100% vibecoded with Claude.** I come up with the ideas, try things out and say what should change. Claude, Anthropic's AI, writes all of the code. I'm telling you up front so you know what you're installing, and all of the code is here if you want to look.

## Why

A MacBook that's plugged in isn't always charging. It can be full, or resting at the charge limit you set. I wanted to see which one it is without opening anything.

<img src="docs/states.webp" width="100%" alt="The icon while charging, plugged in, on battery, running low and in Low Power Mode, on dark and light menu bars">

On battery it turns red at 20%, and in Low Power Mode it's yellow.

## The menu

<table>
<tr>
<td width="50%" valign="top"><img src="docs/menu.webp" alt="Volt's menu: battery percentage, power source, charge limit, Low Power, apps using energy and Battery Settings"><br><b>Click it</b><br>What powers your Mac, the time until it's full, your charge limit, Low Power, and the apps that use a lot of energy.</td>
<td width="50%" valign="top"><img src="docs/options.webp" alt="Volt's options: Show Percentage, Open at Login, About Volt and Quit Volt"><br><b>Right-click it</b><br>The same menu, plus Volt's options: show the percentage, open at login, and Quit.</td>
</tr>
</table>

## Install

1. [**Download Volt**](https://github.com/0xPjus/volt/releases/latest/download/Volt.dmg), open the file and drag Volt into Applications.
2. Open Volt. The first time, macOS says it couldn't check the app, because I don't have a paid Apple developer account. Press **Done**, not Move to Trash.
3. Open **System Settings > Privacy & Security**, scroll down until you see Volt and press **Open Anyway**. You only do this once.
4. Two batteries in your menu bar now? Turn off the built-in one in **System Settings > Menu Bar**. On macOS 14 and 15 it's in **System Settings > Control Center**, under Battery.

It needs a MacBook with macOS 14 or newer.

<details>
<summary><b>How do I know the download is what's in this repo?</b></summary>
<br>

GitHub builds every download from the code on this page, and you can [read each build](https://github.com/0xPjus/volt/actions). To check your copy with [GitHub's command line tool](https://cli.github.com):

```sh
gh attestation verify ~/Downloads/Volt.dmg --repo 0xPjus/volt
```

</details>

## Good to know

- Volt never goes online. It has no account, no tracking and nothing to sign in to.
- Switching Low Power on or off asks for your password, because macOS protects that setting. Volt runs Apple's own `pmset` tool for it and never sees the password.
- The list of apps using a lot of energy is Volt's own estimate, from how busy each app keeps the processor. Apple's list isn't open to other apps.
- Only the built-in battery menu can charge past your limit once. Volt's Charge to Full takes you to Battery Settings instead.
- To remove Volt, right-click it, choose Quit Volt and move it from Applications to the Trash.

<details>
<summary><b>Optional: switch Low Power without typing your password</b></summary>
<br>

This adds a rule to your Mac that lets your user run two exact commands without a password: Low Power on, and Low Power off. Nothing else changes, but it is a change to your Mac's admin rules, so skip it if you're not sure. Paste it in Terminal:

```sh
rule=$(mktemp)
echo "$(id -un) ALL=(root) NOPASSWD: /usr/bin/pmset -a lowpowermode 0, /usr/bin/pmset -a lowpowermode 1" > "$rule"
visudo -cf "$rule" && sudo install -m 440 -o root -g wheel "$rule" /etc/sudoers.d/volt
rm -f "$rule"
```

To undo it: `sudo rm /etc/sudoers.d/volt`

</details>

Found a bug or have an idea? [Open an issue](https://github.com/0xPjus/volt/issues).

## Build it yourself

You need Xcode or its command line tools. An app you build yourself opens right away, without the Open Anyway step.

```sh
git clone https://github.com/0xPjus/volt.git
cd volt
./build.sh install
```

[MIT License](LICENSE). Volt isn't made by or affiliated with Apple or Anthropic.

More apps like this: [Isla](https://github.com/0xPjus/isla), [Refill](https://github.com/0xPjus/refill) and [Rotation](https://github.com/0xPjus/rotation).
