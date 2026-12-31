# Public Weld targets for Blood's first-party packages (`@rules_blood//pkgs:<name>`) and the `bproto` generator.
# Downloaded lazily only when a target depends on one.
load("//rules:pkgs.bzl", "blood_packages_download", "bproto_download")

blood_packages_download(name = "blood_packages")

bproto_download(name = "bproto")
