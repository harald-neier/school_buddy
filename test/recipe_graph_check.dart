import '../lib/recipe_graph.dart';
void main(){
  final a=<String,dynamic>{'id':'a','track':'A'};
  final b=<String,dynamic>{'id':'b','track':'B','dependsOn':['a']};
  if(graphError([a,b])!=null)throw StateError('Valid graph rejected');
  if(graphError([{...a,'dependsOn':['b']},b])==null)throw StateError('Cycle accepted');
  if(graphError([{...a,'dependsOn':['missing']}])==null)throw StateError('Missing dependency accepted');
  if(graphError([{...a,'dependsOn':['b']},{...b,'track':'A','dependsOn':[]}])==null)throw StateError('Implicit cycle accepted');
}
