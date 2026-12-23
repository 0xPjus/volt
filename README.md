<p align="center">
<picture>
<source media="(prefers-reduced-motion: reduce)" srcset="docs/hero-still.webp">
<img src="docs/hero.webp" width="100%" alt="Charging, or just plugged in? Volt's battery icon, blown up until it fills the picture. It fills up with a bolt on it and the word says Charging. At 80% the bolt flips into a plug and the word changes to Just plugged in.">
</picture>
</p>

<p align="center">
<a href="https://github.com/0xPjus/volt/releases/latest/download/Volt.dmg"><img src="docs/download.webp" width="360" alt="Download Volt"></a>
</p>

<h3 align="center">100% vibecoded with Claude</h3>

<p align="center">Free and open source. For MacBooks with macOS 14 or newer, Apple silicon or Intel.</p>

A MacBook that's plugged in isn't always charging. It can be full, or resting at the charge limit you set. I wanted to see which one it is without opening anything. That's why there's **Volt**, a battery icon for your menu bar. A bolt means the battery is really filling up. A plug means your Mac runs on the charger and the battery rests. On battery there's no symbol at all.

About the vibecoding: I come up with the ideas, try things out and say what should change. Claude, Anthropic's AI, writes all of the code. I'm telling you up front so you know what you're installing, and all of the code is here if you want to look.

<br>

<p align="center"><img src="docs/small.webp" width="100%" alt="It's this small. A huge yellow arrow points at Volt's tiny battery icon in a Mac's menu bar, shown at about its real size on a computer."></p>

<p align="center">
<img src="docs/red.webp" width="49%" alt="Red means find a cable. The icon at 20% on battery, with its last bit of charge in red.">
<img src="docs/yellow.webp" width="49%" alt="Yellow means it's saving. The icon in Low Power Mode, filled with yellow.">
</p>

<p align="center">On battery it turns red at 20%. In Low Power Mode it's yellow. The rest of the icon matches your menu bar, dark or light.</p>

<p align="center"><img src="docs/time.webp" width="100%" alt="48 minutes to full. Volt's menu next to a giant 48: battery at 62%, power adapter, 48 min until fully charged, Power Flow at plus 18.4 watts, Low Power, no apps using significant energy, Battery Settings."></p>

<p align="center"><b>Click it</b> and you see what powers your Mac, the time until it's full, your charge limit, Low Power, and the apps that use a lot of energy.</p>

<p align="center">
<img src="docs/power.webp" width="49%" alt="Watts in. Watts out. Volt's Power Flow while charging: 27.4 watts come in from the charger, 18.4 go into the battery and 9 into the Mac.">
<img src="docs/draining.webp" width="49%" alt="Small charger. Big game. Power Flow says Draining: the charger gives 12.9 watts, the Mac uses 17.1, and the battery adds the missing 4.2.">
</p>

<p align="center"><b>Open Power Flow</b> from the menu and watch it live: what the charger gives, what your Mac uses, and what the battery gains. If your charger is too small for what you're doing, you see the battery helping out. Battery health, cycles and the apps that use the most power are in there too.</p>

<p align="center">
<img src="docs/limit.webp" width="49%" alt="Stopped at 80%. On purpose. Volt's menu says the battery is charged to its 80% limit and offers Charge to Full.">
<img src="docs/right-click.webp" width="49%" alt="Right-click for the rest. The menu with Volt's options at the bottom: Show Percentage, Open at Login, About Volt and Quit Volt.">
</p>

<p align="center"><b>Right-click it</b> and you get the same menu plus Volt's options: show the percentage, open at login, and Quit.</p>

## Install

1. [**Download Volt**](https://github.com/0xPjus/volt/releases/latest/download/Volt.dmg), open the file and drag Volt into Applications.
2. Open Volt. The first time, macOS says it couldn't check the app, because I don't have a paid Apple developer account. Press **Done**, not Move to Trash.
3. Open **System Settings > Privacy & Security**, scroll down until you see Volt and press **Open Anyway**. You only do this once.
4. Two batteries in your menu bar now? Turn off the built-in one in **System Settings > Menu Bar**. On macOS 14 and 15 it's in **System Settings > Control Center**, under Battery.

**Volt never goes online.** It has no account, no tracking and nothing to sign in to.

<details>
<summary><b>Good to know: passwords, the energy list, charging past your limit, removing Volt</b></summary>
<br>

- Switching Low Power on or off asks for your password, because macOS protects that setting. Volt runs Apple's own `pmset` tool for it and never sees the password.
- The list of apps using a lot of energy is Volt's own estimate, from how busy each app keeps the processor. Apple's list isn't open to other apps.
- Power Flow reads the power sensors inside your Mac. The watts per app only count the processor, because that's all macOS measures for each app.
- Only the built-in battery menu can charge past your limit once. Volt's Charge to Full takes you to Battery Settings instead.
- To remove Volt, right-click it, choose Quit Volt and move it from Applications to the Trash.

</details>

<details>
<summary><b>How do I know the download is what's in this repo?</b></summary>
<br>

GitHub builds every download from the code on this page, and you can [read each build](https://github.com/0xPjus/volt/actions). To check your copy with [GitHub's command line tool](https://cli.github.com):

```sh
gh attestation verify ~/Downloads/Volt.dmg --repo 0xPjus/volt
```

</details>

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

<details>
<summary><b>Build it yourself</b></summary>
<br>

You need Xcode or its command line tools. An app you build yourself opens right away, without the Open Anyway step.

```sh
git clone https://github.com/0xPjus/volt.git
cd volt
./build.sh install
```

</details>

Found a bug or have an idea? [Open an issue](https://github.com/0xPjus/volt/issues).

[MIT License](LICENSE). Volt isn't made by or affiliated with Apple or Anthropic.

More apps like this: [Isla](https://github.com/0xPjus/isla), [Refill](https://github.com/0xPjus/refill) and [Rotation](https://github.com/0xPjus/rotation).
