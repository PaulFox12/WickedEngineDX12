// GG: the first person weapon's front faces in the depth prepass (wiRenderer.cpp gg_weapon_front_stamp): objectPS_prepass_alphatest
// keeping only what its picture draws solid
#define OBJECTSHADER_COMPILE_PS
#define OBJECTSHADER_LAYOUT_PREPASS_TEX
#define PREPASS
#define GG_WEAPON_FRONT
#include "objectHF.hlsli"
