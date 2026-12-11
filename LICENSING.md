# Licensing

HealthyPaws is free software. It has two parts, because the scanning code it is built on, ClamAV, is released under
version 2 of the GNU General Public License only.

| Part | License |
|---|---|
| Everything not listed below: the app, the menu-bar Helper, the rule engine and the rest | GNU GPL version 3 ([LICENSE](LICENSE)) |
| The programs built on ClamAV (the Scanner and the Updater) and the code they share with the rest of the app | GNU GPL version 2 or later ([LICENSES/GPL-2.0.txt](LICENSES/GPL-2.0.txt)), with the OpenSSL permission below |

Each file in the second part says so in its first lines.

## How the two parts stay separate

The Scanner and the Updater are programs of their own. HealthyPaws talks to them only through macOS's messaging between
processes: they are given an open file or a request, and they send back a verdict or a status. They share no memory or
internal data with the rest of HealthyPaws, and no GPL-3.0 code is ever built into them. Please keep it that way: code
that the Scanner or the Updater needs belongs in the version 2 part.

## OpenSSL permission

ClamAV uses the OpenSSL library, whose license is not compatible with version 2 of the GPL by itself. For the files
under GPL version 2 or later, the copyright holders give permission to link them with the OpenSSL library and to
distribute the combination, as ClamAV itself does. You must obey the GPL in all respects for all of the code other than
OpenSSL. If you change one of these files, you may extend this permission to your version, but you don't have to.

## Other people's work

HealthyPaws is built with ClamAV (GPL version 2) and YARA-X (BSD 3-Clause), among others. Their licenses come with
each release, along with the source that was built.
