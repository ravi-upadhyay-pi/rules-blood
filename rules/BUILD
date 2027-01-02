// Weld package for Blood build rules (`//rules:defs.weld`, `//rules:toolchain.weld`, `//rules:pkgs.weld`).

load(":toolchain.weld", tc)

// Default internal Blood toolchain (`@rules_blood//rules:blood`), downloaded lazily for the host machine.
// Downstream repos inherit this automatically unless they set `config: { blood: { toolchain: "..." } }` in `BUILD`.
tc.blood_toolchain_download(
    name: "blood",
    visibility: ["PUBLIC"],
)

filegroup(
    name: "rules",
    srcs: glob(["*.weld"]),
    visibility: ["PUBLIC"],
)
