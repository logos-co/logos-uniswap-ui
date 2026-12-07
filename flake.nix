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
      # logos-uniswap-backend publishes its config. `lgx-portable` for ui-dev-portable: a
      # portable Basecamp loads only portable variants.
      backendDepNames = map (d: d.name)
        (builtins.fromJSON (builtins.readFile "${uniswap_backend}/metadata.json")).dependencies;
      depPackage = lgx: system: n: "--dep-package ${n}=${uniswap_backend.inputs.${n}.packages.${system}.${lgx}}";
      backendDepsAs = lgx: system: builtins.concatStringsSep " " (map (depPackage lgx system) backendDepNames);
      backendDeps = backendDepsAs "lgx";

      # An app whose backend provides the four intents this app asks for, answering each as
      # tests/intents.mjs tells it, for that test. Not shipped.
      provider = logos-module-builder.lib.mkLogosQmlModule {
        src = ./tests/fixtures/intents-provider;
        configFile = ./tests/fixtures/intents-provider/metadata.json;
        flakeInputs = { inherit logos-module-builder logos-intents-module; };
      };

      # uniswap_backend's contract with no chain behind it, for tests/swaps.mjs: swaps that wait
      # on a signer and end as the test says. Not shipped.
      standin = logos-module-builder.lib.mkLogosModule {
        src = ./tests/fixtures/standin-backend;
        configFile = ./tests/fixtures/standin-backend/metadata.json;
        flakeInputs = { inherit logos-module-builder; };
      };

      wrap = system: name: program: extra:
        let pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
        in "${pkgs.writeShellScript name ''
          exec ${program} ${extra} ${backendDeps system} "$@"
        ''}";
      # `nix run .#ui-tests` also opens the provider beside the app. Requests open as they would
      # for an app a person installed: only soon after a click in the asking app's screen
      # (Basecamp's `dev` counts these as bundled, which open at once). `nix run
      # .#ui-tests-swaps` is the same with the stand-in in uniswap_backend's place (a --module
      # is installed instead of the dependency of that name), and runs tests/swaps.mjs.
      testArgs = system: "--module ${provider.packages.${system}.install} --intents-attention interactive";
      withDeps = system: apps: apps // {
        default = apps.default // { program = wrap system "uniswap-ui" apps.default.program ""; };
        ui-tests = apps.ui-tests // {
          program = wrap system "uniswap-ui-tests" apps.ui-tests.program (testArgs system);
        };
        # A submit given up on waits out the swap call's 82 s: more than Basecamp's 120 s a file.
        ui-tests-swaps = apps.ui-tests // {
          program = wrap system "uniswap-ui-tests-swaps"
            "env UNISWAP_UI_STANDIN=1 LOGOS_TEST_TIMEOUT=\${LOGOS_TEST_TIMEOUT:-360} ${apps.ui-tests.program}"
            "${testArgs system} --module ${standin.packages.${system}.install}";
        };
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

      # tests/backend: UniswapUiBackend itself against fakes of the SDK the builder generates:
      # nothing new starts once the app closes but one status read of a swap nothing will follow,
      # which ends by the unload's deadline, and no swap is withdrawn.
      # `nix build .#checks.<system>.backend-tests`.
      backendTests = system:
        let pkgs = logos-module-builder.inputs.nixpkgs.legacyPackages.${system};
        in pkgs.stdenv.mkDerivation {
          name = "uniswap-ui-backend-tests";
          src = ./.;
          nativeBuildInputs = [ pkgs.cmake pkgs.ninja ];
          buildInputs = [ pkgs.qt6.qtbase pkgs.qt6.qtremoteobjects ];
          dontWrapQtApps = true;
          cmakeDir = "../tests/backend";
          doCheck = true;
          checkPhase = "./unload_test";
          installPhase = "touch $out";
        };
    in
    module // {
      inherit packages;
      apps = builtins.mapAttrs (system: apps:
        if system == "x86_64-windows" || !(apps ? ui-tests) then apps else withDeps system apps)
        module.apps;
      checks = builtins.mapAttrs (system: checks:
        if system == "x86_64-windows" then checks
        else checks // { dev-runners-pass-deps = depsCheck system;
                         backend-tests = backendTests system; }) (module.checks or { });
    };
}
