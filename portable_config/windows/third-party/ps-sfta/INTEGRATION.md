# Updating the association backend

The active script is the exact upstream revision in UPSTREAM.json. The local
wrapper validates its SHA-256 before every use. Keep upstream notices intact;
wrapper behavior belongs in ../../set-default-associations.ps1, not SFTA.ps1.

To prepare an upstream update, choose a specific 40-character commit and its
reviewed SHA-256, then run ../../stage-association-backend.ps1 with -Repository,
-Commit and -Sha256. It downloads only SFTA.ps1 and README.md, validates integrity
and PowerShell syntax, and saves an isolated candidate. It does not execute the
candidate, change defaults, or replace the active backend.

Review the source diff and license. Test on the target Windows version: hash
compatibility, actual Shell executable, fault recovery, no Explorer restarts,
and no implicit system-wide protection changes. Do not treat a successful
registry write as a successful default change. The candidate must expose Set-FTA.

For promotion, stop the association guard, replace SFTA.ps1, README.md and
UPSTREAM.json together with the verified candidate, then run root
mpv-register.bat and tests/portable-storage.py. Revert the code version if verification fails. There
is no background network update and no backup of users' prior default choices.
If a previous backend failure was suspended, remove only
portable_config/cache/associations/association-repair-state.json while the guard is stopped
to explicitly allow one new attempt with the reviewed version.

Repository comparison and exact evidence:
../../../../task-records/2026-11-17-ncm-playback/ASSOCIATION-RESEARCH.md
