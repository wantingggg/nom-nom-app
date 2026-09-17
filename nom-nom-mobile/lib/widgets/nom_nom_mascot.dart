import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

class NomNomMascot extends StatelessWidget {
  const NomNomMascot({super.key, this.size = 120});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_welcome.svg',
      width: size,
      height: size,
    );
  }
}
