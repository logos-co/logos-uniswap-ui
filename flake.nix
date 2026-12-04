{
  description = "Logos uniswap_ui — the Uniswap app, a view over uniswap_backend. Holds no key material.";

  inputs = {
    logos-module-builder.url = "github:logos-co/logos-module-builder";
    # The one dependency: the backend composes the EVM modules and pins them in its own lock.
    uniswap_backend = {
      url = "github:logos-co/logos-uniswap-backend";
      inputs.logos-module-builder.follows = "logos-module-builder";
    };
    # contracts/intents.lidl, for the backend's modules().bind_intents(): the
    # file only, so nothing of intents_module is built or bundled.
    logos-intents-module = {
      url = "github:logos-co/logos-intents-module";
      inputs.logos-module-builder.follows = "logos-module-builder";
    };
  };

  # mkLogosQmlModule, NOT mkLogosModule: the generic builder compiles the plugin but never
  # assembles the QML, so the .lgx step then fails with "view file not found in staged payload".
  outputs = inputs@{ logos-module-builder, uniswap_backend, logos-intents-module, ... }:
    let
      module = logos-module-builder.lib.mkLogosQmlModule {
        src = ./.;
        configFile = ./metadata.json;
        flakeInputs = inputs;
      };

      # uniswap_backend's dependencies, as its lock pins them. Its flake publishes `packages`
      # only, no `config`, so the builder's runners never find them and Basecamp blocks the app
      # as "not installed". Their own dependencies are all in this list. Remove once
      # logos-uniswap-backend publishes its config.
      backendDeps = system:
        let
          names = map (d: d.name)
            (builtins.fromJSON (builtins.readFile "${uniswap_backend}/metadata.json")).dependencies;
        in builtins.concatStringsSep " "
          (map (n: "--dep-package ${n}=${uniswap_backend.inputs.${n}.packages.${system}.lgx}") names);

      # An app whose backend provides the four intents this app asks for, answering each as
      # tests/intents.mjs tells it, for that test. Not shipped.
      provider = logos-module-builder.lib.mkLogosQmlModule {
        src = ./tests/fixtures/intents-provider;
        configFile = ./tests/fixtures/intents-provider/metadata.json;
        flakeInputs = { inherit logos-module-builder logos-intents-module; };
      };

      wrap = system: name: program: extra:
        let pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
        in "${pkgs.writeShellScript name ''
          exec ${program} ${extra} ${backendDeps system} "$@"
        ''}";
      # `nix run .#ui-tests` also opens the provider beside the app, every request opened at
      # once (no click in a screen to wait for).
      withDeps = system: apps: apps // {
        default = apps.default // { program = wrap system "uniswap-ui" apps.default.program ""; };
        ui-tests = apps.ui-tests // {
          program = wrap system "uniswap-ui-tests" apps.ui-tests.program
            "--module ${provider.packages.${system}.install} --intents-attention immediate";
        };
      };
      uiDevWithDeps = system: ui-dev:
        let pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
        in pkgs.writeShellScriptBin "run-logos-standalone-ui" ''
          exec ${ui-dev}/bin/run-logos-standalone-ui ${backendDeps system} "$@"
        '';
    in
    module // {
      packages = builtins.mapAttrs (system: packages:
        if system == "x86_64-windows" then packages
        else packages // { ui-dev = uiDevWithDeps system packages.ui-dev; }) module.packages;
      apps = builtins.mapAttrs (system: apps:
        if system == "x86_64-windows" || !(apps ? ui-tests) then apps else withDeps system apps)
        module.apps;
    };
}
