# nixlab's own core services that are neither a swappable provider (their
# cards come from their interface: lib/build/catalog-site.nix) nor a
# Kubernetes platform service (./platform-services.nix): each one's card on
# the website's Apps page and in catalog.json, "Built in" beside the
# others (kind = "core"). Not the catalog: an app you'd add is a catalog
# entry (catalog/<name>.nix), never listed here.
{
  # modules/core/git-server: the lab's own repository, in a Forgejo of its
  # own (not the catalog's Forgejo, apps.forgejo).
  git-server = {
    title = "Lab git server (Forgejo)";
    description = "Your lab's own repository on one of its nodes, instead of GitHub: Forgejo with Actions checking and rendering every push, the nodes following only what passed, an account for each of the lab's users and Renovate's update pull requests. Not the catalog's Forgejo, which stays yours for anything else.";
    homepage = "https://forgejo.org";
    icon = "forgejo";
    category = "Development";
    guide = "without-github.html";
    switch = "gitServer.enable";
  };
}
