{
  description = "wayfolk Forge 1.20.1 dev shell";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in {
      devShells.${system} = {
        default = pkgs.mkShell {
          packages = [ pkgs.temurin-bin-17 pkgs.curl pkgs.sqlite ];
          JAVA_HOME = "${pkgs.temurin-bin-17}";
          WAYFOLK_CURL_LIB = "${pkgs.curl.out}/lib";
          WAYFOLK_SQLITE_LIB = "${pkgs.sqlite.out}/lib";
        };
        fabric26 = pkgs.mkShell {
          packages = [ pkgs.temurin-bin-25 pkgs.curl pkgs.sqlite ];
          JAVA_HOME = "${pkgs.temurin-bin-25}";
          WAYFOLK_CURL_LIB = "${pkgs.curl.out}/lib";
          WAYFOLK_SQLITE_LIB = "${pkgs.sqlite.out}/lib";
        };
        paper21 = pkgs.mkShell {
          packages = [ pkgs.temurin-bin-21 pkgs.curl pkgs.sqlite ];
          JAVA_HOME = "${pkgs.temurin-bin-21}";
          WAYFOLK_CURL_LIB = "${pkgs.curl.out}/lib";
          WAYFOLK_SQLITE_LIB = "${pkgs.sqlite.out}/lib";
        };
      };
    };
}
