# What the nodes and hosts build from the lab's git server, verified first
# (gitServer.enable). Its checked branch comes over plain HTTP on the LAN
# (gitServer.port), which anyone there who can get between a node and the
# git server's node could answer instead. So every commit on it is signed
# (./native.nix's nixlab-git-sign, with the cluster SSH key's private half,
# secrets.yaml private_ssh_key, which only the nodes have), and what's
# built is checked against its public half, vars.nix clusterSshKey, as the
# machine's current system has it:
#   allowedSigners  vars -> an OpenSSH allowed signers file's text (git's
#                   gpg.ssh.allowedSignersFile, comin's sshAllowedSignersPath)
#   fetch           { pkgs; url; branch; signers; mirror; } -> a program
#                   (nixlab-verified-fetch): the branch's tip fetched into a
#                   local bare repository (mirror) and made its branch only
#                   once its signature checks out; prints the commit. The
#                   nodes' nightly upgrade and the hosts' build from that
#                   mirror (git+file://), never straight from the network, so
#                   what's built is what was verified.
# comin (continuous) verifies the same way itself (sshAllowedSignersPath).
{ lib }:

{
  allowedSigners = vars: ''
    nixlab namespaces="git" ${vars.clusterSshKey}
  '';

  # Whether the lab's upgrades are verified: the git server on, and a
  # cluster key to check against.
  enabled = vars: (vars.gitServer.enable or false) && lib.hasPrefix "ssh-" (vars.clusterSshKey or "");

  fetch =
    {
      pkgs,
      url,
      branch,
      signers,
      mirror,
    }:
    pkgs.writeShellApplication {
      name = "nixlab-verified-fetch";
      runtimeInputs = [
        pkgs.git
        pkgs.openssh
        pkgs.coreutils
      ];
      text = ''
        mirror=${lib.escapeShellArg mirror}
        [ -d "$mirror/objects" ] || git init -q --bare "$mirror"
        git -C "$mirror" fetch -q --no-tags ${lib.escapeShellArg url} ${lib.escapeShellArg "+refs/heads/${branch}:refs/nixlab/incoming"}
        sha=$(git -C "$mirror" rev-parse refs/nixlab/incoming)
        if ! git -C "$mirror" -c gpg.ssh.allowedSignersFile=${signers} verify-commit "$sha" 2>/dev/null; then
          echo "nixlab: ${branch} at ''${sha:0:7} (${url}) isn't signed by the lab's git server (the cluster key, vars.nix clusterSshKey): not building it. Staying on what was verified last." >&2
          # Nothing of it stays to be built by its commit either.
          git -C "$mirror" update-ref -d refs/nixlab/incoming
          git -C "$mirror" prune --expire=now
          exit 1
        fi
        git -C "$mirror" update-ref ${lib.escapeShellArg "refs/heads/${branch}"} "$sha"
        echo "$sha"
      '';
    };
}
