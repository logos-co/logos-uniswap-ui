{
  description = "Logos uniswap_ui — the Uniswap app, a view over uniswap_backend. Holds no key material.";

  inputs = {
    logos-module-builder.url = "github:logos-co/logos-module-builder";
    # The one dependency: the backend composes the EVM modules and pins them in its own lock.
    uniswap_backend = {
      url = "github:logos-co/logos-uniswap-backend";
      inputs.logos-module-builder.follows = "logos-module-builder";
    };
  };

  # mkLogosQmlModule, NOT mkLogosModule: the generic builder compiles the plugin but never
  # assembles the QML, so the .lgx step then fails with "view file not found in staged payload".
  outputs = inputs@{ logos-module-builder, uniswap_backend, ... }:
    let
      module = logos-module-builder.lib.mkLogosQmlModule {
        src = ./.;
        configFile = ./metadata.json;
        flakeInputs = inputs;
      };

      # uniswap_backend's dependencies, as its lock pins them. Its flake publishes `packages`
      # only, no `config`, so the builder's runners never find them and Basecamp blocks the app
      # as "not installed". Their own dependencies are all in this list. Remove once
      # logos-uniswap-backend publishes its config. `lgx-portable` for ui-dev-portable: a
      # portable Basecamp loads only portable variants.
      backendDepNames = map (d: d.name)
        (builtins.fromJSON (builtins.readFile "${uniswap_backend}/metadata.json")).dependencies;
      depPackage = lgx: system: n: "--dep-package ${n}=${uniswap_backend.inputs.${n}.packages.${system}.${lgx}}";
      backendDepsAs = lgx: system: builtins.concatStringsSep " " (map (depPackage lgx system) backendDepNames);
      backendDeps = backendDepsAs "lgx";

      wrap = system: name: program:
        let pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
        in "${pkgs.writeShellScript name ''
          exec ${program} ${backendDeps system} "$@"
        ''}";
      withDeps = system: apps: apps // {
        default = apps.default // { program = wrap system "uniswap-ui" apps.default.program; };
        ui-tests = apps.ui-tests // { program = wrap system "uniswap-ui-tests" apps.ui-tests.program; };
      };
      uiDevWithDeps = system: ui-dev: bin: deps:
        let pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
        in pkgs.writeShellScriptBin bin ''
          exec ${ui-dev}/bin/${bin} ${deps system} "$@"
        '';
      packages = builtins.mapAttrs (system: packages:
        if system == "x86_64-windows" then packages
        else packages // {
          ui-dev = uiDevWithDeps system packages.ui-dev "run-logos-standalone-ui" backendDeps;
          ui-dev-portable = uiDevWithDeps system packages.ui-dev-portable
            "run-logos-standalone-ui-portable" (backendDepsAs "lgx-portable");
        }) module.packages;

      # Both dev runners hand Basecamp every one of those dependencies, the portable runner
      # their portable builds: `nix build .#checks.<system>.dev-runners-pass-deps`.
      depsCheck = system:
        let
          pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
          dev = "${packages.${system}.ui-dev}/bin/run-logos-standalone-ui";
          portable = "${packages.${system}.ui-dev-portable}/bin/run-logos-standalone-ui-portable";
          expect = script: lgx: builtins.concatStringsSep "\n" (map (n: ''
            grep -qF -- ${pkgs.lib.escapeShellArg (depPackage lgx system n)} ${script} \
              || { echo "${script} does not pass ${n}'s ${lgx}"; exit 1; }
          '') backendDepNames);
        in pkgs.runCommand "dev-runners-pass-deps" { } ''
          ${expect dev "lgx"}
          ${expect portable "lgx-portable"}
          touch $out
        '';
    in
    module // {
      inherit packages;
      apps = builtins.mapAttrs (system: apps:
        if system == "x86_64-windows" || !(apps ? ui-tests) then apps else withDeps system apps)
        module.apps;
      checks = builtins.mapAttrs (system: checks:
        if system == "x86_64-windows" then checks
        else checks // { dev-runners-pass-deps = depsCheck system; }) (module.checks or { });
    };
}
