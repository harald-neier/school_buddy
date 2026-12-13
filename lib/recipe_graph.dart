/// Validates explicit dependencies together with the existing implicit order.
String? graphError(List<Map<String,dynamic>> steps) {
  final edges=<String,Set<String>>{};
  final previous=<String,String>{};
  for(final s in steps){
    final id=s['id'];
    if(id is! String || id.isEmpty || edges.containsKey(id)) return 'Ungültige Schritt-ID.';
    final deps=s['dependsOn']??[];
    if(deps is! List || deps.any((v)=>v is! String)) return 'Ungültige Voraussetzungen.';
    final track='${s['track']??''}'.toLowerCase();
    edges[id]={...deps.cast<String>(),if(previous.containsKey(track)) previous[track]!};
    previous[track]=id;
  }
  final visiting=<String>{}, finished=<String>{};
  bool visit(String id){
    if(finished.contains(id))return true;
    if(!edges.containsKey(id)||!visiting.add(id))return false;
    for(final dep in edges[id]!){if(!visit(dep))return false;}
    visiting.remove(id);finished.add(id);return true;
  }
  return edges.keys.every(visit)?null:'Voraussetzungen enthalten einen Kreis oder einen fehlenden Schritt.';
}

String? trackGraphError(Map<String,Set<String>> edges) {
 final visiting=<String>{}, finished=<String>{};
 bool visit(String n){if(finished.contains(n))return true;if(!edges.containsKey(n)||!visiting.add(n))return false;for(final dep in edges[n]!){if(!visit(dep))return false;}visiting.remove(n);finished.add(n);return true;}
 return edges.keys.every(visit)?null:'Voraussetzungen enthalten einen Kreis oder einen fehlenden Strang.';
}
