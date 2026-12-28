import 'package:flutter/material.dart';

/// Der Rand um ein Formular, mit Platz fuer die Leiste unten.
///
/// Android legt die Navigationsleiste - den Strich zum Wischen oder die
/// drei Knoepfe - ueber den Inhalt. Eine feste Zahl reicht darum nicht:
/// die letzte Zeile stand sonst halb darunter und war nicht zu lesen.
///
/// Genommen wird `viewPadding`, nicht `padding`: mit offener Tastatur
/// faellt `padding.bottom` auf null, die Leiste ist aber weiter da.
EdgeInsets formularRand(BuildContext context, {double seiten = 16}) {
  final unten = MediaQuery.viewPaddingOf(context).bottom;
  return EdgeInsets.fromLTRB(seiten, seiten, seiten, seiten + unten);
}

/// Wie hoch die Leiste unten ist - null, wo es keine gibt.
double unten(BuildContext context) => MediaQuery.viewPaddingOf(context).bottom;
