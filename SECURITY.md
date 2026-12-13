# Security policy

## Report a vulnerability

Please report security problems **privately**, not in a public issue, a discussion or on Discord:

**[Report a vulnerability](https://github.com/ibuhs/Xenith/security/advisories/new)**

Say what an attacker could do, how to reproduce it, which commit you built, and your iPhone model and iOS version. Do not attach disc images, game files or account details. A small file made by hand that triggers the problem is ideal.

Xenith is maintained by one person in their spare time. I will answer as soon as I can, keep you informed while I work on a fix, and credit you in the advisory if you like. Please give me a fair chance to fix the problem before you write about it.

## Supported versions

Only the latest commit on `main` gets fixes. There are no maintained older versions.

## There is no official download

Xenith is published as source code only. A finished app contains compiled game code, so this project never offers one. **An `.ipa` or a ready-made Xenith from anywhere else does not come from this project**, and could contain anything. That matters all the more because the app can hold your PlayStation and Xbox sign-ins.

## What counts

Reports about these are especially welcome:

| Part | Examples |
| --- | --- |
| Save backups (`ios-app/save_archive.cpp`) | A `.zip` that writes outside the game's folder or corrupts memory |
| Disc images and the linked folder (`ios-app/disc_image.h`, `ios-app/importer.cpp`) | An image that crashes the importer or corrupts memory |
| Streaming pages (`apps`) | A sign-in that leaks, or a page that gets out of its allowed sites |
| Shared logs | Private data that ends up in `xenith.log` |
| Build scripts and workflows | Anything that runs code it should not |

Problems in the parts Xenith builds on are best reported to their own projects: [ReXGlue](https://github.com/rexglue/rexglue-sdk), [XeniOS](https://github.com/xenios-jp/XeniOS) and [Pylux](https://github.com/ForWard-Technologies-LLC/Pylux). If you are unsure where a problem belongs, report it here.

Please open a normal [issue](https://github.com/ibuhs/Xenith/issues/new/choose) for a game that crashes or renders wrongly, unless a file from someone else can cause it. Cheating in a game and changing your own saves are not security problems.

## How your data is handled

- PlayStation sign-ins and console keys are stored in the iOS Keychain, readable on that device only. You sign in on Sony's own page.
- The Xbox page keeps its session in the app's web storage, as a browser would. You sign in on Microsoft's own page, and the main page can only open Xbox and Microsoft sites.
- Xenith has no server of its own, no analytics and no ads. It sends a log only when you share it yourself.
- Save backups are ordinary `.zip` files and are **not encrypted**.

The client ID and key in `apps/playstation/RemotePlay/RemoteAccount.swift` identify Sony's Remote Play app. They are the same for everyone, are also used by the Chiaki clients, and give no access to an account.
