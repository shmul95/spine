# Pure merge core of the settings composer (underscore prefix: import-tree
# does not load this file as a module).
#
#   { lib }: { fragments, mergeKeys, userOverrides } -> { merged, conflicts }
#
# fragments     attrsOf attrs, fragment name -> JSON fragment
# mergeKeys     top-level keys deep-merged instead of reported as conflicts
# userOverrides applied last, wins over everything
# conflicts     list of { key; owners; } for duplicate top-level keys
{ lib }:
{ fragments, mergeKeys, userOverrides }:
let
  names = lib.sort builtins.lessThan (builtins.attrNames fragments);

  ownersOf = key: builtins.filter (n: fragments.${n} ? ${key}) names;

  allKeys = lib.sort builtins.lessThan
    (lib.unique (lib.concatMap (n: builtins.attrNames fragments.${n}) names));

  conflicts = map (key: { inherit key; owners = ownersOf key; })
    (builtins.filter
      (k: !(builtins.elem k mergeKeys) && builtins.length (ownersOf k) > 1)
      allKeys);

  # lists concatenate, attrsets merge recursively, anything else: right wins
  mergeVal = a: b:
    if builtins.isList a && builtins.isList b then a ++ b
    else if builtins.isAttrs a && builtins.isAttrs b then
      a // builtins.mapAttrs
        (k: v: if a ? ${k} then mergeVal a.${k} v else v) b
    else b;

  mergeTop = acc: frag:
    acc // builtins.mapAttrs
      (k: v:
        if builtins.elem k mergeKeys && acc ? ${k}
        then mergeVal acc.${k} v
        else v)
      frag;

  fromFragments = builtins.foldl' (acc: n: mergeTop acc fragments.${n}) { } names;
in
{
  inherit conflicts;
  merged = lib.recursiveUpdate fromFragments userOverrides;
}
