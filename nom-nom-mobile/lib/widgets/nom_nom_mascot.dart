import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

class NomNomGroupDiningMascot extends StatelessWidget {
  const NomNomGroupDiningMascot({super.key, this.size = 120});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_group_dining.svg',
      width: size,
      height: size,
    );
  }
}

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

class NomNomProfileMascot extends StatelessWidget {
  const NomNomProfileMascot({super.key, this.size = 96});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_profile.svg',
      width: size,
      height: size,
    );
  }
}

class NomNomThinkingMascot extends StatelessWidget {
  const NomNomThinkingMascot({super.key, this.size = 56});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_thinking.svg',
      width: size,
      height: size,
    );
  }
}

class NomNomAiGuideMascot extends StatelessWidget {
  const NomNomAiGuideMascot({super.key, this.size = 96});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_ai_guide.svg',
      width: size,
      height: size,
    );
  }
}

class NomNomFavouriteMascot extends StatelessWidget {
  const NomNomFavouriteMascot({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_favourite.svg',
      width: size,
      height: size,
    );
  }
}

class NomNomResetMascot extends StatelessWidget {
  const NomNomResetMascot({super.key, this.size = 120});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_reset.svg',
      width: size,
      height: size,
    );
  }
}

class NomNomEmptyMascot extends StatelessWidget {
  const NomNomEmptyMascot({super.key, this.size = 100});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_empty.svg',
      width: size,
      height: size,
    );
  }
}

class NomNomLocationMascot extends StatelessWidget {
  const NomNomLocationMascot({super.key, this.width = 260});

  final double width;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_location_mascot.svg',
      width: width,
    );
  }
}

class NomNomBudgetMascot extends StatelessWidget {
  const NomNomBudgetMascot({super.key, this.width = 260});

  final double width;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_budget_mascot.svg',
      width: width,
    );
  }
}

class NomNomDistanceMascot extends StatelessWidget {
  const NomNomDistanceMascot({super.key, this.width = 260});

  final double width;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_distance_mascot.svg',
      width: width,
    );
  }
}

class NomNomNotificationMascot extends StatelessWidget {
  const NomNomNotificationMascot({super.key, this.size = 92});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_notification.svg',
      width: size,
      height: size,
    );
  }
}

class NomNomSleepingMascot extends StatelessWidget {
  const NomNomSleepingMascot({super.key, this.size = 92});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_sleeping.svg',
      width: size,
      height: size,
    );
  }
}

class NomNomChatHistoryMascot extends StatelessWidget {
  const NomNomChatHistoryMascot({super.key, this.size = 92});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/images/nom_nom_mascot_chat_history.svg',
      width: size,
      height: size,
    );
  }
}

/// Width of the mascots in the 136 px circle on the authentication screens.
/// Their artwork fills the file almost to its edges, so this is smaller than
/// for mascots with wide transparent margins. The web pages use the same size
/// (nom-nom-api/hosting/public/assets/reset/reset.css).
const authMascotWidth = 86.0;

/// Height of a mascot [width] wide, from these files' 158 x 120 viewBox.
/// Given with the width because flutter_svg sizes by height alone otherwise.
double authMascotHeight(double width) => width * 120 / 158;

class NomNomForgotPasswordMascot extends StatelessWidget {
  const NomNomForgotPasswordMascot({super.key, this.width = authMascotWidth});

  final double width;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      // The drawing sits slightly up and left in its file; this centres it.
      offset: Offset(width * 0.022, width * 0.012),
      child: SvgPicture.asset(
        'assets/images/nom_nom_mascot_forgot_password.svg',
        width: width,
        height: authMascotHeight(width),
      ),
    );
  }
}

class NomNomVerifyEmailMascot extends StatelessWidget {
  const NomNomVerifyEmailMascot({super.key, this.width = authMascotWidth});

  final double width;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      // The drawing sits slightly up and left in its file; this centres it.
      offset: Offset(width * 0.013, width * 0.012),
      child: SvgPicture.asset(
        'assets/images/nom_nom_mascot_verify_email.svg',
        width: width,
        height: authMascotHeight(width),
      ),
    );
  }
}
