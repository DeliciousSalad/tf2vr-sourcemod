#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2>
#include <tf2_stocks>

int g_RunCmdCount = 0;
int g_RunCmdBadValues = 0;
int g_RunCmdChangedCount = 0;
int g_PostThinkCount = 0;
int g_WeaponSwitchCount = 0;
int g_OnTakeDamageCount = 0;

public Plugin myinfo =
{
	name = "TF2VR SourceMod Smoke Test",
	author = "TF2VR",
	description = "Verifies CUserCmd, SDKHooks, SDKTools, and TF2 Tools ABI parity",
	version = "1.0.0"
};

public void OnPluginStart()
{
	RegServerCmd("sm_tfvr_smoke", Cmd_Smoke, "Run TF2VR SourceMod ABI smoke test");
	RegServerCmd("sm_tfvr_smoke_stats", Cmd_Stats, "Print TF2VR SourceMod ABI smoke stats");
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
		{
			HookClient(i);
		}
	}
	PrintToServer("[TFVR_SMOKE] Plugin loaded successfully.");
}

public void OnClientPutInServer(int client)
{
	HookClient(client);
}

void HookClient(int client)
{
	SDKHook(client, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
	SDKHook(client, SDKHook_WeaponSwitch, Hook_WeaponSwitch);
	SDKHook(client, SDKHook_PostThink, Hook_PostThink);
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3],
	int &weapon, int &subtype, int &cmdnum, int &tickcount, int &seed, int mouse[2])
{
	if (!IsClientInGame(client))
		return Plugin_Continue;

	g_RunCmdCount++;

	if (tickcount < 0 || tickcount > 10000000 ||
		FloatAbs(vel[0]) > 2000.0 || FloatAbs(vel[1]) > 2000.0 || FloatAbs(vel[2]) > 2000.0 ||
		FloatAbs(angles[0]) > 360.0 || FloatAbs(angles[1]) > 360.0 || FloatAbs(angles[2]) > 360.0)
	{
		g_RunCmdBadValues++;
		if (g_RunCmdBadValues <= 5)
		{
			PrintToServer("[TFVR_SMOKE] BAD CUserCmd: tick=%d vel=(%.1f,%.1f,%.1f) ang=(%.1f,%.1f,%.1f) btn=%d",
				tickcount, vel[0], vel[1], vel[2], angles[0], angles[1], angles[2], buttons);
		}
		return Plugin_Continue;
	}

	if (g_RunCmdCount % 25 == 0)
	{
		buttons |= IN_SCORE;
		g_RunCmdChangedCount++;
		return Plugin_Changed;
	}

	return Plugin_Continue;
}

public Action Hook_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	g_OnTakeDamageCount++;
	return Plugin_Continue;
}

public Action Hook_WeaponSwitch(int client, int weapon)
{
	g_WeaponSwitchCount++;
	return Plugin_Continue;
}

public void Hook_PostThink(int client)
{
	g_PostThinkCount++;
}

public Action TF2_OnPlayerTeleport(int client, int teleporter, bool &result)
{
	return Plugin_Continue;
}

public Action Cmd_Smoke(int args)
{
	bool holiday = TF2_IsHolidayActive(TFHoliday_Birthday);
	PrintToServer("[TFVR_SMOKE] TF2_IsHolidayActive(Birthday)=%d", holiday ? 1 : 0);

	int tested = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i))
			continue;

		tested++;
		char wep[64];
		GetClientWeapon(i, wep, sizeof(wep));
		float pos[3];
		GetClientAbsOrigin(i, pos);

		TF2_AddCondition(i, TFCond_Ubercharged, 2.0);
		TF2_StunPlayer(i, 1.0, 0.5, TF_STUNFLAGS_SMALLBONK);
		TF2_SetPlayerPowerPlay(i, true);
		TF2_SetPlayerPowerPlay(i, false);
		TF2_RegeneratePlayer(i);

		pos[2] += 4.0;
		TeleportEntity(i, pos, NULL_VECTOR, NULL_VECTOR);

		if (tested == 1)
		{
			SDKHooks_TakeDamage(i, i, i, 25.0, DMG_GENERIC);
			TF2_RespawnPlayer(i);
		}
		else if (tested == 2)
		{
			ForcePlayerSuicide(i);
		}

		PrintToServer("[TFVR_SMOKE] Tested client=%d wep=%s ok", i, wep);
		if (tested >= 3)
			break;
	}

	PrintToServer("[TFVR_SMOKE] Native suite tested %d alive clients.", tested);
	return Plugin_Handled;
}

public Action Cmd_Stats(int args)
{
	PrintToServer("[TFVR_SMOKE] STATS runcmd=%d bad_runcmd=%d changed=%d postthink=%d wepswitch=%d takedmg=%d",
		g_RunCmdCount, g_RunCmdBadValues, g_RunCmdChangedCount,
		g_PostThinkCount, g_WeaponSwitchCount, g_OnTakeDamageCount);
	return Plugin_Handled;
}
