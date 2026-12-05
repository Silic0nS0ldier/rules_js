# Lazy `__links` repositories for `npm_link_all_packages`

Status: draft proposal against `aspect_rules_js` 3.6.1.

## Summary

Loading the BUILD package that calls `npm_link_all_packages()` (the pnpm root package, normally `//:`)
today forces Bazel to fetch **every** `npm__<pkg>__links` repository and load its `defs.bzl`, because the
generated `@npm//:defs.bzl` `load()`s a macro from each of them. The macros then run at loading time
to declare the package-store targets.

This proposal turns each `__links` repository into a set of ordinary **targets that return providers**
and changes `@npm//:defs.bzl` to declare the root-package targets with **labels** pointing at them.
The `load()`s go away. Labels are not resolved during loading, so `bazel query //:*` (and the loading
of any target that happens to share the root package) needs only the `@npm` hub repository. A `__links`
repository is fetched only when a target that uses it is **analysed**.

## Background: the current design

### Repositories

`npm_translate_lock` (via the `npm` module extension) generates, per locked package:

| Repository                     | Contents                                                                                      | Fetch cost        |
| ------------------------------ | --------------------------------------------------------------------------------------------- | ----------------- |
| `npm__<pkg>__<ver>`            | Downloaded and extracted tarball, `:pkg` target, `package_json.bzl` (bin macros)              | Network + extract |
| `npm__<pkg>__<ver>__links`     | `defs.bzl` only (`BUILD.bazel` is just `exports_files(["defs.bzl"])`)                          | Cheap, but one per package |
| `npm` (hub)                    | `defs.bzl` with `npm_link_all_packages`, `npm_link_targets`, and one `load()` per `__links` repo | Cheap            |

Each `__links/defs.bzl` holds the package's data, inlined as arguments to two macros:

```starlark
def npm_imported_package_store_internal():
    _npm_imported_package_store_internal(
        key = "get-stream@9.0.1",
        package = "get-stream",
        version = "9.0.1",
        root_package = "",
        deps = {
            ":.aspect_rules_js/node_modules/@sec-ant+readable-stream@0.4.1": "@sec-ant/readable-stream",
            ":.aspect_rules_js/node_modules/is-stream@4.0.1": "is-stream",
        },
        ref_deps = {
            ":.aspect_rules_js/node_modules/@sec-ant+readable-stream@0.4.1/ref": "@sec-ant/readable-stream",
            ":.aspect_rules_js/node_modules/is-stream@4.0.1/ref": "is-stream",
        },
        lc_deps = {},
        has_lifecycle_build_target = False,
        has_transitive_closure = False,
        npm_package_target = "@@aspect_rules_js++npm+npm__get-stream__9.0.1//:pkg",
        # ... lifecycle env / execution requirements / exclude patterns
    )

def npm_link_imported_package_store_internal(link_name = PACKAGE, dev = False):
    _npm_link_imported_package_store_internal(link_name, dev, bins = {}, link_visibility = [...], ...)
```

The hub loads all of them up front:

```starlark
load("@npm__at_azure_abort-controller__2.2.0__links//:defs.bzl", store_0 = "npm_imported_package_store_internal")
load("@npm__at_bazel_runfiles__6.5.0__links//:defs.bzl", link_13 = "npm_link_imported_package_store_internal", store_13 = "npm_imported_package_store_internal")
# ... one per package

def npm_link_all_packages(name = "node_modules", imported_links = [], prod = True, dev = True):
    if is_root:
        store_0()
        store_1()
        # ... one per package
    if is_importer:
        _LINK_PACKAGE_FNS[bazel_package]()  # calls link_N(...) for the importer's direct deps
    ...
```

### What loading `//:` costs today

```mermaid
flowchart LR
    BUILD["//:BUILD.bazel"] -->|load| HUB["@npm//:defs.bzl"]
    HUB -->|"load (×N)"| L1["@npm__a__links//:defs.bzl"]
    HUB -->|"load (×N)"| L2["@npm__b__links//:defs.bzl"]
    HUB -->|"load (×N)"| L3["… N more"]
    L1 -. "fetch repo" .-> R1[("npm__a__links")]
    L2 -. "fetch repo" .-> R2[("npm__b__links")]
    L3 -. "fetch repo" .-> R3[("…")]
    BUILD -->|"npm_link_all_packages()"| EXP["macro expansion:<br>~4–8 targets per package<br>in //:"]
```

Every edge above is **loading phase**. It is paid by anything that loads `//:`, including `bazel query //:*`,
`bazel build //:some_unrelated_target`, and IDE integrations, whether or not any npm package is used.

Measured in `vscode-git-monolithic-extension` (Bazel 10.0.0rc4, one cold sample in a fresh output base):

| Metric                                         | Value                      |
| ---------------------------------------------- | -------------------------- |
| `load()`s from `@npm//:defs.bzl`               | 428                        |
| `__links` repositories fetched to load `//:`   | 428                        |
| Wall time fetching them (parallel)             | ~0.5 s of a ~5.0 s query   |
| `npm_link_all_packages` execution              | ~0.2 s                     |
| Rules in `//:` after expansion                 | 1,739                      |

All `__links` repositories are also invalidated together when rules_js itself (and so the repository
rule implementation) changes, so a rules_js upgrade re-fetches all of them at the next load of `//:`.

### Package-store targets per package (root package)

`<store>` below is `.aspect_rules_js/node_modules/<name>@<version>`.

| Target                    | Rule                     | `src`                                    | `deps`         | When              |
| ------------------------- | ------------------------ | ---------------------------------------- | -------------- | ----------------- |
| `<store>/ref`             | `npm_package_store`      | —                                        | —              | always            |
| `<store>/pkg`             | `npm_package_store`      | tarball `:pkg` or `<store>/pkg_lc`       | `ref_deps`     | always            |
| `<store>`                 | `npm_package_store`      | tarball `:pkg`, or none if closure/lc    | `deps`         | always            |
| `<store>/dir`             | `filegroup`              | `<store>` (package directory output group) | —            | always            |
| `<store>/pkg_pre_lc_lite` | `npm_package_store`      | —                                        | `ref_deps`     | lifecycle only    |
| `<store>/pkg_pre_lc`      | `npm_package_store`      | —                                        | `lc_deps`      | lifecycle only    |
| `<store>/lc`              | `js_run_binary` (macro)  | tarball + `<store>/pkg_pre_lc`           | —              | lifecycle only    |
| `<store>/pkg_lc`          | `npm_package_internal`   | `<store>/lc`                             | —              | lifecycle only    |

And per importer package, per direct dependency:

| Target                   | Rule                       | Points at   |
| ------------------------ | -------------------------- | ----------- |
| `node_modules/<pkg>`     | `npm_link_package_store`   | `//:<store>` |
| `node_modules/<pkg>/dir` | `filegroup`                | `node_modules/<pkg>` |

## Goals

- Loading the root package (and any importer package) loads **only** `@npm//:defs.bzl` from npm-generated
  repositories. No `__links` repository is fetched during loading.
- A `__links` repository is fetched only when a target that uses it is analysed.
- Same public labels, providers and on-disk `node_modules` layout; ideally byte-identical actions so
  remote/disk caches stay warm across the switch.
- Keep `select()`-based lifecycle platform arguments.

## Non-goals

- Reducing the number of targets in the root package (see [Constraints](#constraints)).
- Changing how tarball repositories (`npm__<pkg>__<ver>`) or `package_json.bzl` bin macros are generated,
  beyond updating store labels if they are renamed.
- Changing `npm_import` used directly (without `npm_translate_lock`).

## Constraints

These come from Bazel itself and shape the design:

1. **Target names are fixed at loading time.** Every target that may be requested must be declared when
   the BUILD file is evaluated. `@npm//:defs.bzl` therefore still needs the list of store names and
   anything that changes *which* targets exist (`has_lifecycle_build_target`).
2. **Outputs belong to the declaring package.** `npm_package_store` declares its directory under its own
   package (`utils.package_store_prefix(ctx.label.repo_name, ctx.label.package)`) and rejects deps from
   another package. The store targets must stay in the root package; they cannot move into `__links`.
3. **Providers cannot add dependency edges.** The configured-target graph is built from attributes known
   at loading time. To keep dependency *lists* out of loading, the edges have to be routed through a
   target that owns them (an extra hop), not computed from a provider.
4. **`ref`/`pkg`/terminal split breaks cycles.** npm dependency cycles are legal. Today they are cut by
   `/ref` targets having no deps. Any hop introduced by this design must preserve that property.
5. **Symbolic macros can't produce these names.** `macro()` children must be named `name` or `name`
   followed by `_`, `-` or `.`; the existing `/ref`, `/dir` suffixes are not allowed. `macro()` also needs
   Bazel 8, while rules_js supports Bazel ≥ 7.6. The new expansion stays a legacy macro.

## Proposed design

### Overview

```mermaid
flowchart LR
    BUILD["//:BUILD.bazel"] -->|load| HUB["@npm//:defs.bzl"]
    BUILD -->|"npm_link_all_packages()"| EXP["~4–8 thin targets per package in //:<br>(attributes are labels)"]
    EXP -. "label only, resolved at analysis" .-> L1["@npm__a__links//:info, :deps, :ref_deps"]
    EXP -. "label only, resolved at analysis" .-> T1["@npm__a//:pkg (tarball)"]
```

Loading `//:` now touches one npm-generated repository. The dotted edges are only followed when one of
the root targets is analysed, and then only for that package and its dependency closure.

### `__links` repository contents

`defs.bzl` is replaced (or joined, see [Compatibility](#compatibility)) by a real `BUILD.bazel`:

```starlark
load("@aspect_rules_js//npm/private:npm_links.bzl", "npm_links_deps", "npm_links_info")

npm_links_info(
    name = "info",
    key = "get-stream@9.0.1",
    package = "get-stream",
    version = "9.0.1",
    has_transitive_closure = False,
    exclude_package_contents = [...],  # presets already expanded
    bins = {},
    lifecycle_hooks_env = {},
    lifecycle_hooks_execution_requirements = {},
    use_default_shell_env = False,
    visibility = ["//visibility:public"],
)

npm_links_deps(
    name = "deps",
    deps = {
        "@@//:.aspect_rules_js/node_modules/@sec-ant+readable-stream@0.4.1": "@sec-ant/readable-stream",
        "@@//:.aspect_rules_js/node_modules/is-stream@4.0.1": "is-stream",
    },
    visibility = ["//visibility:public"],
)

npm_links_deps(
    name = "ref_deps",
    deps = {
        "@@//:.aspect_rules_js/node_modules/@sec-ant+readable-stream@0.4.1/ref": "@sec-ant/readable-stream",
        "@@//:.aspect_rules_js/node_modules/is-stream@4.0.1/ref": "is-stream",
    },
    visibility = ["//visibility:public"],
)

# Only for packages with lifecycle hooks:
# npm_links_deps(name = "lc_deps", deps = {...})
```

- Dependency labels become **absolute**. Today they are relative (`":.aspect_rules_js/..."`) because the
  macro runs inside the root package; inside `__links` they must name the link workspace and root
  package explicitly (`@@//` for the main repository, `@@<repo>//<root_package>:` in general).
- `:info` has **no label attributes**. It is pure data.
- Each dependency role is its own target. This is what keeps the graph acyclic (see
  [Dependency graph](#dependency-graph-and-cycles)).
- The tarball label is *not* routed through `__links`; the hub already knows it (see below). Analysing
  `/ref` therefore never downloads a tarball.

New providers (private to rules_js):

```starlark
NpmLinksInfo = provider(fields = [
    "key", "package", "version", "has_transitive_closure", "exclude_package_contents",
    "bins", "lifecycle_hooks_env", "lifecycle_hooks_execution_requirements", "use_default_shell_env",
])

# deps: list of (NpmPackageStoreInfo, alias), in the same order as the attribute
NpmLinksDepsInfo = provider(fields = ["deps"])
```

`npm_links_deps` forwards the `NpmPackageStoreInfo` of each dependency plus its alias, exactly the data
`npm_package_store` currently reads from its own `deps` attribute.

### Hub `@npm//:defs.bzl`

No `load()` from `__links` repositories. Per-package data shrinks to what loading needs:

```starlark
_STORES = [
    # (store name, links :info label, tarball label, has_lifecycle_build_target)
    ("get-stream@9.0.1", Label("@npm__get-stream__9.0.1__links//:info"), Label("@npm__get-stream__9.0.1//:pkg"), False),
    ("zod@4.6.7",        Label("@npm__zod__4.6.7__links//:info"),        Label("@npm__zod__4.6.7//:pkg"),        False),
    # ...
]
```

- `Label(...)` is evaluated with the hub's repository mapping, which can see its sibling repositories;
  constructing a `Label` does **not** fetch the repository.
- Lifecycle packages additionally carry `lifecycle_hooks_env` and `lifecycle_hooks_execution_requirements`
  (see [Lifecycle hooks](#lifecycle-hooks)). They are few, so this keeps the hub small.

`npm_link_all_packages` becomes:

```starlark
def npm_link_all_packages(name = "node_modules", imported_links = [], prod = True, dev = True):
    ...
    if is_root:
        for store_name, info, src, has_lc in _STORES:
            _npm_imported_package_store(
                name = ".aspect_rules_js/node_modules/" + store_name,
                info = info,
                src = src,
                has_lifecycle_build_target = has_lc,
            )
    if is_importer:
        for link_name, store_name, is_dev in _LINKS.get(bazel_package, []):
            _npm_link_imported_package_store(
                name = "node_modules/" + link_name,
                store = "//:.aspect_rules_js/node_modules/" + store_name,
                dev = is_dev,
            )
    _npm_link_all_packages(name, imported_links, prod, dev, link_targets, is_importer)
```

`_LINK_TARGETS`, `npm_link_targets`, first-party (`_fp_link_N`) and local package stores
(`_npm_local_package_store`) are unchanged. They are already inline in the hub.

### Root-package targets per package

`_npm_imported_package_store(name, info, src, has_lifecycle_build_target)` expands to the targets below,
deriving the sibling labels with `info.same_package_label("deps")` etc. (`links:x` below):

| Target                 | Attributes                                                                 |
| ---------------------- | -------------------------------------------------------------------------- |
| `name/ref`             | `info = links:info`                                                        |
| `name/pkg`             | `info = links:info`, `deps_from = links:ref_deps`, `src = src` or `:name/pkg_lc` |
| `name`                 | `info = links:info`, `deps_from = links:deps`, `src = src` (unless lifecycle); uses `src` only when `info.has_transitive_closure` is false |
| `name/dir`             | `filegroup` (unchanged)                                                    |
| lifecycle targets      | as today, with `deps_from = links:ref_deps` / `links:lc_deps`              |

`npm_package_store` gains two optional attributes:

- `info` (provides `NpmLinksInfo`): when set, `key`, `package`, `version`, `exclude_package_contents`
  and `bins` are read from it instead of from string attributes.
- `deps_from` (provides `NpmLinksDepsInfo`): when set, used instead of `deps`.

The implementation merges both sources into the same internal structures, so the actions it registers
are identical to today's. Existing callers (local stores, `npm_import` users) keep using the string and
`deps` attributes.

Because `.aspect_rules_js/` is an implementation detail, the store targets may instead use a new rule
kind; extending the existing rule is simply the smaller change.

### Linking into importer packages

`node_modules/<pkg>` stays an `npm_link_package_store` whose `src` is the root store target, as today.
The only per-package value it currently takes from `__links` is `bins`; it moves into the store's
provider (from `NpmLinksInfo.bins`). The `.bin/` files are declared at analysis time, so that is enough.
`dev` and visibility stay as load-time arguments.

### Lifecycle hooks

`/lc` remains a `js_run_binary` declared by the hub macro, keeping the existing platform `select()`s for
`--platform`, `--arch` and `--libc`. The values it needs at loading time are:

| Value                                    | Source                         |
| ---------------------------------------- | ------------------------------ |
| package name, tarball label (`$(execpath)`) | hub `_STORES`               |
| `select()`ed platform arguments          | unchanged, in the macro        |
| `env`, `execution_requirements`, `use_default_shell_env` | hub (lifecycle packages only) |

Alternative: replace `js_run_binary` with a small rule that reads `env` and execution requirements from
`NpmLinksInfo`, with the `select()`s as a `select()`-valued attribute on that rule. That keeps the hub
free of lifecycle data, at the cost of reimplementing part of `js_run_binary`.

### Dependency graph and cycles

Example: `a` and `b` depend on each other, with the transitive-closure layout.

Today (edges are attributes in `//:`):

```mermaid
flowchart TD
    A["//:…/a@1"] -->|deps| AP["//:…/a@1/pkg"]
    A -->|deps| BP["//:…/b@1/pkg"]
    AP -->|deps| BR["//:…/b@1/ref"]
    BP -->|deps| AR["//:…/a@1/ref"]
    AP -->|src| AT[("@npm__a//:pkg")]
    BP -->|src| BT[("@npm__b//:pkg")]
```

Proposed (one extra hop per dependency role):

```mermaid
flowchart TD
    A["//:…/a@1"] -->|deps_from| AD["@npm__a__links//:deps"]
    AD --> AP["//:…/a@1/pkg"]
    AD --> BP["//:…/b@1/pkg"]
    AP -->|deps_from| ARD["@npm__a__links//:ref_deps"]
    ARD --> BR["//:…/b@1/ref"]
    BP -->|deps_from| BRD["@npm__b__links//:ref_deps"]
    BRD --> AR["//:…/a@1/ref"]
    AR -->|info| AI["@npm__a__links//:info"]
    BR -->|info| BI["@npm__b__links//:info"]
    AP -->|src| AT[("@npm__a//:pkg")]
    BP -->|src| BT[("@npm__b//:pkg")]
```

`/ref` depends only on `:info`, which has no label attributes, so every path ends there. A single
`import` target carrying all of `deps`, `ref_deps` and `:info` would create
`a/pkg → b_import → a/ref → a_import → b/pkg → …`, a cycle.

### Phases compared

```mermaid
sequenceDiagram
    autonumber
    participant U as bazel query //:*
    participant L as Loading
    participant R as Repo fetch
    U->>L: load //:BUILD.bazel
    rect rgb(255, 235, 235)
    note over L,R: Today
    L->>R: fetch @npm
    loop for each of N packages
        L->>R: fetch @npm__pkg__links
        L->>L: load defs.bzl
    end
    L->>L: run N store macros
    end
    rect rgb(235, 255, 235)
    note over L,R: Proposed
    L->>R: fetch @npm
    L->>L: declare N × thin targets
    end
```

`bazel query //:*` never analyses anything, so the proposed design skips the `__links` repositories entirely.

```mermaid
sequenceDiagram
    autonumber
    participant U as bazel build //packages/git:node_modules/get-stream
    participant L as Loading
    participant A as Analysis
    participant R as Repo fetch
    rect rgb(255, 235, 235)
    note over U,R: Today
    U->>L: load //packages/git and //: (store targets)
    L->>R: fetch @npm
    loop for each of N packages (428)
        L->>R: fetch @npm__pkg__links
        L->>L: load defs.bzl
    end
    L->>L: run N store macros
    L->>A: configure get-stream and its closure (3 packages)
    loop for each of k packages in the closure (3)
        A->>R: fetch @npm__pkg (tarball)
    end
    end
    rect rgb(235, 255, 235)
    note over U,R: Proposed
    U->>L: load //packages/git and //: (store targets)
    L->>R: fetch @npm
    L->>L: declare N × thin targets
    L->>A: configure get-stream and its closure (3 packages)
    loop for each of k packages in the closure (3)
        A->>R: fetch @npm__pkg__links
        A->>R: fetch @npm__pkg (tarball)
    end
    end
```

Building a package today costs N `__links` fetches (428 here) during loading. It now costs k (3 here), during
analysis, where k is the size of the package's dependency closure. Tarball fetches are the same in both.

## Comparison

| Aspect                                     | Today                                         | Proposed                                                    |
| ------------------------------------------ | --------------------------------------------- | ----------------------------------------------------------- |
| npm repos fetched to load `//:`            | hub + every `__links` (428 here)              | hub only                                                    |
| `.bzl` files loaded for `//:`              | hub + every `__links/defs.bzl`                | hub only                                                    |
| Targets declared in `//:`                  | ~4–8 per package (1,739 here)                 | Same names, same count                                      |
| Attributes per store target                | Full dicts of dep labels, strings, flags      | 1–3 labels (+ lifecycle values for lifecycle packages)      |
| Hub `defs.bzl` size                        | `load()` + call per package                   | One tuple per package                                       |
| `__links` repos fetched at analysis        | none extra (already fetched)                  | Only those in the analysed closure                          |
| Analysis graph                             | store → store                                 | store → links target → store (one extra node per role)      |
| rules_js upgrade                           | All `__links` refetched at next load of `//:` | Refetched lazily, per package, when analysed                |
| Lockfile change                            | Hub + changed `__links` refetched at load     | Hub at load; changed `__links` when analysed                |
| Actions / outputs                          | —                                             | Identical (goal), so caches stay valid                       |
| Public labels and providers                | —                                             | Unchanged                                                   |
| Bazel version support                      | ≥ 7.6                                         | ≥ 7.6 (no symbolic macros)                                  |

What does **not** improve: the cost of declaring the targets in `//:` (~0.2 s here). Constraints 1 and 2
fix the target count; only the per-target attribute size shrinks.

## Compatibility

Public and stable (must not change):

- `//<importer>:node_modules/<pkg>`, `//<importer>:node_modules/<pkg>/dir`, `//<importer>:node_modules`,
  `//<importer>:node_modules/@scope`.
- Providers on those targets (`JsInfo`, `NpmPackageStoreInfo`, the package directory output group).
- The `node_modules/` layout in `bazel-bin`.
- `npm_link_targets()` results.

Implementation details (free to change), but regenerated together so they must stay consistent:

- Everything under `//:.aspect_rules_js/`.
- `package_json.bzl` in each tarball repository hard-codes `_store_target` and `_store_target_dir`
  (`npm_import.bzl`, `_store_target = Label("@<link_workspace>//<root>:<store>")`). Keep those two
  names, or update the template.
- Importer link targets for workspace packages reference `//:.aspect_rules_js/node_modules/<store>`
  (`npm_translate_lock_generate.bzl`).

Kept for direct `npm_import` users:

- `__links/defs.bzl` and its `npm_link_imported_package` / `npm_imported_package_store_internal` macros
  continue to be generated alongside the new `BUILD.bazel`. They are only loaded by users who load them,
  so they cost nothing for `npm_translate_lock` users.

Observable differences:

- `bazel query 'deps(//:node_modules/x)'` includes `@npm__*__links//:*` nodes (and fetches those repos).
- `bazel query --output=build` / `attr()` on store targets shows the new attributes.
- Aspects that propagate along `deps` of `npm_package_store` see the extra hop. Any in-tree aspects
  (rules_ts, Gazelle JS, `aspect configure`) need checking; propagating along `deps_from` too fixes it.

## Rollout

1. Add `npm_links_info` / `npm_links_deps` rules and the `info` / `deps_from` attributes on
   `npm_package_store` (and `bins` via provider on `npm_link_package_store`).
2. Generate `__links/BUILD.bazel` targets alongside the existing `defs.bzl`.
3. Add an `npm_translate_lock` attribute (for example `lazy_links = True`) that switches hub generation to
   the label-only form. Default off.
4. Verify: identical action keys for a sample workspace (`aquery` diff), e2e tests, and a loading
   benchmark (`bazel query //:*` cold and warm, counting fetched repositories via `--profile`).
5. Flip the default in the next major release; later drop the old hub generation path.

## Alternatives considered

### Inline all per-package data in the hub

The module extension already has every value it writes into `__links/defs.bzl`. Writing those values
straight into `@npm//:defs.bzl` removes the per-package `load()`s and repository fetches with **no** graph
or provider changes and byte-identical targets.

| | Inline in hub | Proposed (providers) |
| --- | --- | --- |
| `__links` fetched for `//:` | none | none |
| Hub size | Large (all dep dicts) | Small |
| Target attributes | Unchanged (large) | 1–3 labels |
| Dep data loaded | All, always | Only for analysed closure |
| Implementation risk | Low | Medium (extra hop, new rules) |

This is the simpler fallback, and a reasonable first step: it captures the repository-fetch saving
immediately, and the provider design can follow to shrink the hub and target attributes.

### Lazy macro expansion

Bazel's lazy expansion of symbolic macros would not help here: constraint 5 rules out symbolic macros
for these names, and the macro's defining `.bzl` must be loaded regardless.

## Open questions

- Should `:info` be folded into the hub (it is small) so `/ref` needs no external edge at all? Trade-off:
  hub size vs. one fewer fetch per analysed package.
- Does any downstream ruleset depend on `npm_package_store`'s `deps` attribute directly (aspects,
  `ctx.rule.attr.deps`)?
- How large is the saving in a workspace with thousands of packages, warm vs. cold, local vs.
  `--remote_download_minimal`? The single measurement above is from a ~430-package workspace.
