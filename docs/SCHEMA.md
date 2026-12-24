# Catalogue format

One file per area: `catalog/<area>.json`, UTF-8 without BOM. Check it with `pwsh tools/Test-Catalog.ps1 [-Area <area>]`.

```jsonc
{
  "area": "telemetry",
  "title": { "en": "Telemetry", "es": "Telemetría" },
  "entries": [ {
    "id": "telemetry.diagtrack",              // <area>.<slug>, never reused
    "title": { "en": "", "es": "" },          // what the user gets, one line, no jargon
    "desc":  { "en": "", "es": "" },          // what changes, 1-3 plain sentences
    "level": "safe",                          // see Levels
    "risk": "low",                            // low | medium | high
    "security": false,                        // true if it lowers protection against attackers in any way
    "undo": "full",                           // full | partial | none
    "undoNote": { "en": "", "es": "" },       // required when undo is not "full": what does not come back, or how
    "breaks": { "en": "", "es": "" },         // what stops working; required when risk is not low
    "builds": { "min": 19045, "max": 26999 }, // optional; OS build numbers, either end may be missing
    "editions": ["Enterprise", "Education"],  // optional; only when Windows ignores it on the others (EditionID values)
    "restart": "none",                        // none | explorer | signout | reboot: needed for the change to be felt
    "actions": [ ... ],
    "evidence": {
      "kind": "docs",                         // docs (Microsoft documents it) | observed (the effect was measured: linked, or seen in our tests, with the build) |
                                              // direct (it acts on the very thing it names: a switch of Windows, an app, a service, a task. Never for a promise of speed)
      "note": "",                             // one or two sentences: what proves it (for a value, the Windows file that names it), and since/until which build
      "refs": ["https://..."]                 // may be empty only for direct, or for what we saw ourselves
    }
  } ],
  "rejected": [ {                             // tweaks left out on purpose
    "targets": ["reg|HKLM\\...|Value", "service|X", "task|\\Microsoft\\...", "appx|Name"],  // * and ? allowed
    "why": "placebo",                         // placebo | obsolete | harmful | out-of-scope
    "reason": "",                             // English, one or two sentences
    "refs": []
  } ]
}
```

## Levels

Presets are cumulative: `balanced` includes `safe`, and so on.

| level | meaning |
|---|---|
| `safe` | Nobody will miss it. Fully reversible, no feature a normal person uses is lost. |
| `balanced` | The default. Removes what most people consider bloat; at most a rarely used feature is lost, and it can be had back. |
| `strong` | For people who know what they want: loses features some people use. |
| `extreme` | Everything that can go while Windows still boots, updates, opens apps, prints from a wired connection, has network and sound. May be hard to undo. |
| `optional` | In no preset. Matters of taste (dark mode, file extensions), hardware and sign-in features only you can judge (Bluetooth, fingerprint), things not proven enough yet, and **everything with `security: true`**. |

Rules the validator enforces: `security: true` is always `optional`; `undo: none` is never `safe` or `balanced`;
`safe` is always low risk and `undo: full`.

## Actions

Declarative: detection, apply, check and undo come from the type, so an entry never carries code.
Undo restores the value recorded before the change, so do not write defaults into entries.
Any action may carry its own `builds`. **A target may appear only once in the whole catalogue.**

| type | fields | meaning |
|---|---|---|
| `registry` | `path`, `name`, `kind`, `value` | Set a value. `path` starts `HKLM\` or `HKCU\` (the signed-in user, also when elevated as someone else). `kind`: DWord, QWord, String, ExpandString, MultiString, Binary (array of bytes). `name: ""` is the default value. |
| `registry` | the same plus `needsKey: true` | Set it only where the key already exists (values of a program or component that may not be installed). |
| `registry` | `path`, `name`, `op: "delete"` | Delete a value. |
| `registry` | `path`, `op: "deleteKey"` | Delete a key and everything under it (saved first). |
| `service` | `name`, `startup` | `Disabled`, `Manual`, `Automatic` or `AutomaticDelayed`; `Disabled` also stops it. Use the template name for per-user services (`CDPUserSvc`). Drivers work too. |
| `task` | `path`, `name` | Disable a scheduled task. `path` starts and ends with `\`. `name` may use `*`. |
| `appx` | `name`, `storeId` | Remove a Store app for every user and stop it returning for new ones. `name` is the package name without publisher, may use `*`. `storeId` lets undo reinstall it from the Store: give it when it exists. `system: true` for packages Windows marks as non-removable. |
| `capability` | `name` | Remove a Windows capability (`App.StepsRecorder`, without the `~~~~` part). |
| `feature` | `name`, `state` | Optional feature `disabled` or `enabled`. |
| `procedure` | `name`, `args` | The rare thing none of the above can express. Code lives in `engine/procedures.ps1` with detect, apply and undo. |

Missing service, task, capability or feature means nothing to do, not an error, so list old names too.

Keep entries at the size of one user decision: one entry per app, but one entry for "advertising ID" even if it takes four values.
