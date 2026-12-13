// Local German ingredient parser; unknown expressions remain editable.
List<String> parseIngredient(String input) {
  final original = input.trim();
  var rest = original;
  String amount = '', unit = '';
  const numbers = {'null':0,'ein':1,'eine':1,'einen':1,'eins':1,'einem':1,'zwei':2,'drei':3,'vier':4,'fünf':5,'sechs':6,'sieben':7,'acht':8,'neun':9,'zehn':10,'elf':11,'zwölf':12,'dreizehn':13,'vierzehn':14,'fünfzehn':15,'sechzehn':16,'siebzehn':17,'achtzehn':18,'neunzehn':19,'zwanzig':20,'dreißig':30,'vierzig':40,'fünfzig':50,'sechzig':60,'siebzig':70,'achtzig':80,'neunzig':90};
  int? wordNumber(String s) {
    if (numbers.containsKey(s)) return numbers[s];
    for (final scale in ['tausend','hundert']) {
      final i=s.indexOf(scale);
      if(i>=0){final a=i==0?1:wordNumber(s.substring(0,i));final tail=s.substring(i+scale.length);final b=tail.isEmpty?0:wordNumber(tail);if(a!=null&&b!=null)return a*(scale=='tausend'?1000:100)+b;}
    }
    final i=s.indexOf('und');
    if(i>0){final a=numbers[s.substring(0,i)];final b=numbers[s.substring(i+3)];if(a!=null&&b!=null&&a<10&&b>=20)return a+b;}
    return null;
  }
  final fraction=RegExp(r'^(?:(?:ein(?:e[nm]?)?|1)\s+)?(halb(?:e[nmrs]?)?|viertel|dreiviertel)\b\s*',caseSensitive:false).firstMatch(rest);
  final numeric=RegExp(r'^(\d+\s*/\s*\d+|\d+(?:[,.]\d+)?)(?=\s|[a-zA-ZäöüÄÖÜ]|$)\s*').firstMatch(rest);
  final word=RegExp(r'^([^\s]+)\s*').firstMatch(rest);
  if(fraction!=null){final f=fraction.group(1)!.toLowerCase();amount=f.startsWith('halb')?'0,5':f=='viertel'?'0,25':'0,75';rest=rest.substring(fraction.end);}
  else if(numeric!=null){amount=numeric.group(1)!;if(amount.contains('/')){final parts=amount.split('/');final a=double.tryParse(parts[0].trim());final b=double.tryParse(parts[1].trim());if(a==null||b==null||b==0)return ['', '', original];amount=(a/b).toString().replaceAll('.',',');}rest=rest.substring(numeric.end);}
  else if(word!=null){final w=word.group(1)!.toLowerCase();final n=wordNumber(w);if(w=='eineinhalb'||w=='anderthalb'||n!=null){amount=n!=null?'$n':'1,5';rest=rest.substring(word.end);}}
  const units={'kilogramm':'kg','kilo':'kg','kg':'kg','gramm':'g','gram':'g','g':'g','dekagramm':'dag','deka':'dag','dag':'dag','dkg':'dag','milligramm':'mg','mg':'mg','milliliter':'ml','ml':'ml','zentiliter':'cl','cl':'cl','deziliter':'dl','dl':'dl','liter':'Liter','l':'Liter','esslöffel':'EL','el':'EL','teelöffel':'TL','tl':'TL','prise':'Prise','prisen':'Prise','schuss':'Schuss','schüsse':'Schuss','stück':'Stück','stücke':'Stück','packung':'Packung','packungen':'Packung','päckchen':'Päckchen','becher':'Becher','tasse':'Tasse','tassen':'Tasse','bund':'Bund','dose':'Dose','dosen':'Dose','zehe':'Zehe','zehen':'Zehe','scheibe':'Scheibe','scheiben':'Scheibe'};
  if(amount.isNotEmpty){
    // Recognizers may split Dekagramm or emit phonetic variants.
    final deka=RegExp(r'^(?:deka(?:\s*gramm?)?|deka\s*g|deka?gramm?|deca(?:\s*gramm?)?|decka|dag|dkg)\.?\s+',caseSensitive:false).firstMatch(rest);
    if(deka!=null){unit='dag';rest=rest.substring(deka.end);}
    else {final m=RegExp(r'^([^\s]+)\s+').firstMatch(rest);if(m!=null){final u=units[m.group(1)!.toLowerCase().replaceFirst(RegExp(r'\.$'),'')];if(u!=null){unit=u;rest=rest.substring(m.end);}}}}
  if(rest.trim().isEmpty)return ['', '', original];
  return [amount,unit,rest.trim()];
}
