/**
 * ========================================================================
 * Plugin [skvtools] l4d_triggers
 * Creates an alternative handler for trigger outputs.
 * ========================================================================
 *
 * This program is free software; you can redistribute it and/or modify it under
 * the terms of the GNU General Public License, version 3.0, as published by the
 * Free Software Foundation.
 *
 * This small plugin provides an alternative way to handle trigger outputs (trigger_multiple, 
 * trigger_once, etc.) by checking bounding volume intersections in OnGameFrame, reducing the 
 * minimum reaction time down to 0.01 seconds. It has no external dependencies beyond the standard 
 * SourceMod 1.12 API.
 * 
 * In Left 4 Dead, stock triggers reset and re-fire outputs for all players every time a bot 
 * (Survivor or Infected) spawns, regardless of whether it spawned inside the volume or not. 
 * As a result, players currently touching the trigger fire false outputs that trigger hooks. 
 * This was the main reason for creating this plugin. Additionally, stock trigger volumes cannot be rotated.
 * 
 * This plugin ignores bot spawns, supports complex brush shapes (such as C-shaped triggers, 
 * thanks to @gvazdas (https://forums.alliedmods.net/member.php?u=149879) as well 
 * as custom rotated boxes on all axes (m_angRotation), and emulates standard stock trigger 
 * behavior—including m_iEntireTeam (0, 2, 3) checks, m_flWait cooldowns, m_bDisabled states, 
 * allowincap and allowghost parameters, and entity filters (filter_activator_team, 
 * filter_activator_name, filter_activator_class, and filter_multi with Negate support).
 * 
 * Callbacks are invoked independently without triggering stock Hammer I/O (FireEntityOutput), 
 * preventing duplicate map outputs or conflicts with standard HookSingleEntityOutput hooks. 
 * It also supports Action return values, allowing callbacks to return Plugin_Handled or Plugin_Stop 
 * to stop further hook propagation for that output.
 * 
 * Supported Outputs:
 * - OnStartTouch
 * - OnStartTouchAll
 * - OnTrigger
 * - OnEndTouch
 * - OnEndTouchAll
 * - OnEntireTeamStartTouch
 * - OnEntireTeamEndTouch
 * 
 * Usage is as close as possible to the standard SourceMod API: it utilizes the built-in EntityOutput 
 * functions HookSingleTriggerOutput and UnhookSingleTriggerOutput (for intercepting events).
 * Also available are the function GetTriggerTouchPos, designed to retrieve the coordinates of a 
 * touch event, and the function IsClientInTrigger, which checks whether a client is currently inside 
 * any trigger volume on the map and retrieves the coordinates of the contact point (does not require 
 * an active HookSingleTriggerOutput hook; supports rotated boxes and complex brush shapes).
 **/

#pragma 	semicolon 1
#include 	<sourcemod>
#include 	<sdktools>

#pragma 	newdecls required
#include 	<skvtools_triggers>

public Plugin myinfo = 
{
	name 		= "[skvtools] l4d_triggers",
	author 		= "Skv",
	description = "Creates an alternative handler for trigger outputs.",
	version 	= "2.7",
	url 		= "https://forums.alliedmods.net/showthread.php?p=2847702#post2847702"
}

#define 	MIN_TRIGGER_INTERVAL	0.01
#define 	MAX_HOOKS 				512

enum 		OutputID
{			
			OutputName_None = 0,
			OutputName_OnTrigger,
			OutputName_OnStartTouch,
			OutputName_OnStartTouchAll,
			OutputName_OnEndTouch,
			OutputName_OnEndTouchAll,
			OutputName_OnEntireTeamStartTouch,
			OutputName_OnEntireTeamEndTouch
};

int 		g_iHookID				[MAX_HOOKS + 1];
OutputID 	g_iOutputID				[MAX_HOOKS + 1];
int 		g_iRef					[MAX_HOOKS + 1];

bool 		g_bOnce					[MAX_HOOKS + 1];

Function 	g_func					[MAX_HOOKS + 1];
Handle 		g_hPlugin				[MAX_HOOKS + 1];

bool 		g_bThinkActive;
float 		g_flNextThinkTime;

#define 	MAX_TRIGGERS 			512
int 		g_iTriggerRef			[MAX_TRIGGERS + 1];
float 		g_flTriggerNextTime		[MAX_TRIGGERS + 1];
float 		g_vecTriggerTouchPos	[MAX_TRIGGERS + 1][3];

#define 	MAX_ACTIVATORS 			MAXPLAYERS
int 		g_iActivator			[MAX_TRIGGERS + 1][MAX_ACTIVATORS + 1];

public APLRes AskPluginLoad2(Handle hPlugin, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead && GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "Plugin only supports Left4Dead and Left4Dead 2");
		return APLRes_SilentFailure;
	}
	
	CreateNative("HookSingleTriggerOutput", 	native_HookTriggerOutput);
	CreateNative("UnhookSingleTriggerOutput", 	native_UnhookTriggerOutput);
	CreateNative("GetTriggerTouchPos", 			native_GetTriggerTouchPos);
	CreateNative("IsClientInTrigger", 			native_IsClientInTrigger);
	
	return APLRes_Success;
}

public void OnNotifyPluginUnloaded(Handle plugin)
{
	for (int iD = 1; iD <= MAX_HOOKS; iD++)
	{
		if (g_iHookID[iD] && g_hPlugin[iD] == plugin)
		{
			Hook_RemoveID(iD);
		}
	}
}

public void OnPluginStart()
{
	HookEvent("round_end", Event_round_end, EventHookMode_PostNoCopy);
}

public void OnMapEnd()
{
	HookId_RemoveAll();
	TriggerData_RemoveAll();
	InTrigger_RemoveAll();
	
	g_bThinkActive = false;
	g_flNextThinkTime = 0.0;
}

void Event_round_end(Handle event, const char [] name, bool dontBroadcast)
{
	HookId_RemoveAll();
	TriggerData_RemoveAll();
	InTrigger_RemoveAll();
	
	g_bThinkActive = false;
	g_flNextThinkTime = 0.0;
}

any native_HookTriggerOutput(Handle hPlugin, int numParams)
{
	int	iTrigger = GetNativeCell(1);
	if (!IsEntityValid(iTrigger))
	{
		ThrowNativeError(429, "\"Invalid Entity index %d!\"", iTrigger);
		return false;
	}
	
	if (HasEntProp(iTrigger, Prop_Data, "m_spawnflags"))
	{
		int iSpawnFlags = GetEntProp(iTrigger, Prop_Data, "m_spawnflags");
		if (!(iSpawnFlags & (1 | 64)))
		{
			ThrowNativeError(429, "\"Invalid spawnflags %d, trigger must support Clients (1) or Everything (64).\"", iSpawnFlags);
			return false;
		}
	}
	
	char sOutput[MAX_NAME_LENGTH];
	GetNativeString(2, sOutput, sizeof(sOutput));
	
	Function func = GetNativeFunction(3);
	
	bool bOnce;
	if (numParams == 4)
	{
		bOnce = view_as<bool>(GetNativeCell(4));
	}
	
	OutputID outputid = GetTrigger_OutputId(sOutput);
	if (outputid == OutputName_None)
	{
		ThrowNativeError(429, "\"Invalid sOutput %s!\"", sOutput);
		return false;
	}
	
	if (outputid == OutputName_OnEntireTeamStartTouch || outputid == OutputName_OnEntireTeamEndTouch)
	{
		if (HasEntProp(iTrigger, Prop_Data, "m_iEntireTeam"))
		{
			int iEntireTeam = GetEntProp(iTrigger, Prop_Data, "m_iEntireTeam");
			if (iEntireTeam != 0 && iEntireTeam != 2 && iEntireTeam != 3)
			{
				ThrowNativeError(429, "\"Invalid entireteam %d, supported value 0, 2, 3.\"", iEntireTeam);
				return false;
			}
		}
	}
	
	if (!Hook_Create(outputid, EntIndexToEntRef(iTrigger), func, hPlugin, bOnce))
	{
		return false;
	}
	
	if (!TriggerData_Create(EntIndexToEntRef(iTrigger)))
	{
		return false;
	}
	
	if (!g_bThinkActive)
	{
		g_bThinkActive = true;
		g_flNextThinkTime = 0.0;
	}
	
	return true;
}

any native_UnhookTriggerOutput(Handle hPlugin, int numParams)
{
	int	iTrigger 	= GetNativeCell(1);
		
	if (!IsEntityValid(iTrigger))
	{
		ThrowNativeError(429, "\"Invalid Entity index %d!\"", iTrigger);
		return false;
	}
	
	char sOutput[MAX_NAME_LENGTH];
	GetNativeString(2, sOutput, sizeof(sOutput));
		
	Function func 	= GetNativeFunction(3);
	
	OutputID outputid 	= GetTrigger_OutputId(sOutput);
	if (outputid == OutputName_None)
	{
		return false;
	}
	
	return Hook_Remove(outputid, EntIndexToEntRef(iTrigger), func, hPlugin);
}

any native_GetTriggerTouchPos(Handle hPlugin, int numParams)
{
	int iTrigger = GetNativeCell(1);
	if (!IsEntityValid(iTrigger))
	{
		return false;
	}

	int iD = TriggerData_Get(EntIndexToEntRef(iTrigger));
	if (!iD)
	{
		return false;
	}

	SetNativeArray(2, g_vecTriggerTouchPos[iD], 3);
	return true;
}

bool TriggerData_Create(int iRef)
{
	if (TriggerData_Get(iRef))
	{
		return true;
	}
	
	float flGameTime 	= GetGameTime();
		
	for (int i = 1; i <= MAX_TRIGGERS; i++)
	{
		if (!g_iTriggerRef[i])
		{
			g_iTriggerRef		[i] = iRef;
			g_flTriggerNextTime	[i] = flGameTime;
			
			return true;
		}
	}
	
	return false;
}

int TriggerData_Get(int iRef)
{
	for (int i = 1; i <= MAX_TRIGGERS; i++)
	{
		if (g_iTriggerRef[i] == iRef)
		{
			return i;
		}
	}
	
	return 0;
}

void TriggerData_Remove(int triggerid)
{
	HooksScanToClear(g_iTriggerRef[triggerid]);
	
	for (int i = 1; i <= MAX_ACTIVATORS; i++)
	{
		g_iActivator[triggerid][i] = 0;
	}
	
	g_iTriggerRef		[triggerid] = 0;
	g_flTriggerNextTime	[triggerid] = 0.0;
}

void TriggerData_RemoveAll()
{
	for (int i = 1; i <= MAX_TRIGGERS; i++)
	{
		g_iTriggerRef		[i] = 0;
		g_flTriggerNextTime	[i] = 0.0;
	}
}

int Hook_Create(OutputID outputid, int iRef, Function func, Handle hPlugin, bool bOnce)
{
	int iD = Hook_GetID(outputid, iRef, func, hPlugin);
	if (iD)
	{
		return 0;
	}
	
	for (int i = 1; i <= MAX_HOOKS; i ++)
	{
		if (!g_iHookID[i])
		{
			g_iHookID		[i] = i;
			
			g_iOutputID		[i] = outputid;
			g_iRef			[i] = iRef;
			g_func			[i] = func;
			g_hPlugin		[i] = hPlugin;
			g_bOnce			[i] = bOnce;
						
			return i;
		}
	}
	
	return 0;
}

int Hook_GetID(OutputID outputid, int iRef, Function func, Handle hPlugin)
{
	for (int i = 1; i <= MAX_HOOKS; i ++)
	{
		if (g_iOutputID		[i] == outputid &&
			g_iRef			[i] == iRef &&
			g_func			[i] == func &&
			g_hPlugin		[i] == hPlugin)
		{
			return i;
		}
	}
	
	return 0;
}

bool Hook_Remove(OutputID outputid, int iRef, Function func, Handle hPlugin)
{
	int iD = Hook_GetID(outputid, iRef, func, hPlugin);
	if (!iD)
	{
		return false;
	}
	
	Hook_RemoveID(iD);
	
	return true;
}

void HooksScanToClear(int iRef)
{
	for (int iD = 1; iD <= MAX_HOOKS; iD++)
	{
		if (g_iHookID[iD])
		{
			if (g_iRef[iD] == iRef)
			{
				Hook_RemoveID(iD);
			}
		}
	}
}

bool TriggerData_HasHook(int iRef)
{
	for (int i = 1; i <= MAX_HOOKS; i++)
	{
		if (g_iHookID[i])
		{
			if (g_iRef[i] == iRef)
			{
				return true;
			}
		}
	}
	
	return false;
}

void Hook_RemoveID(int iD)
{
	g_iHookID		[iD] = 0;
	
	g_iOutputID		[iD] = OutputName_None;
	g_iRef			[iD] = 0;
	g_func			[iD] = INVALID_FUNCTION;
	g_hPlugin		[iD] = null;
	g_bOnce			[iD] = false;
}

void HookId_RemoveAll()
{
	for (int i = 1; i <= MAX_HOOKS; i ++)
	{
		g_iHookID		[i] = 0;
			
		g_iOutputID		[i] = OutputName_None;
		g_iRef			[i] = 0;
		g_func			[i] = INVALID_FUNCTION;
		g_hPlugin		[i] = null;
		g_bOnce			[i] = false;
	}
}

public void OnGameFrame()
{
	if (!g_bThinkActive)
	{
		return;
	}
	
	float flGameTime = GetGameTime();
	if (flGameTime < g_flNextThinkTime)
	{
		return;
	}
	
	g_flNextThinkTime = flGameTime + MIN_TRIGGER_INTERVAL - 0.001;
	
	int count = 0;
	
	for (int iD = 1; iD <= MAX_TRIGGERS; iD ++)
	{
		if (g_iTriggerRef[iD] != 0)
		{
			if (TriggerData_HasHook(g_iTriggerRef[iD]) && OnThink_TriggerID(iD))
			{
				count++;
			}
			else
			{
				TriggerData_Remove(iD);
			}
		}
	}
	
	if (!count)
	{
		g_bThinkActive = false;
		g_flNextThinkTime = 0.0;
	}
}

bool OnThink_TriggerID(int triggerid)
{
	int iTrigger = EntRefToEntIndex(g_iTriggerRef[triggerid]);
	if (!IsEntityValid(iTrigger))
	{
		return false;
	}
	
	if (GetEntProp(iTrigger, Prop_Data, "m_bDisabled"))
	{
		return true;
	}
	
	float trigger_pos[3], trigger_ang[3], effMins[3], effMaxs[3];
	
	GetEntPropVector(iTrigger, Prop_Data, "m_vecAbsOrigin", trigger_pos);
	GetEntPropVector(iTrigger, Prop_Data, "m_angAbsRotation", trigger_ang);
	
	GetEntPropVector(iTrigger, Prop_Data, "m_vecMins", effMins);
	GetEntPropVector(iTrigger, Prop_Data, "m_vecMaxs", effMaxs);
	
	bool bIsAABB = IsAABB(trigger_ang, effMins, effMaxs);
		
	int iActivator;
	int iInTriggerCount;
	int iInTriggerCountOld;
	int iAliveCount;
	
	int iEntireTeam;
	if (HasEntProp(iTrigger, Prop_Data, "m_iEntireTeam"))
	{	
		iEntireTeam = GetEntProp(iTrigger, Prop_Data, "m_iEntireTeam");
	}
	
	bool bAllowIncap = true;
	if (HasEntProp(iTrigger, Prop_Data, "m_bAllowIncap"))
	{
		bAllowIncap = view_as<bool>(GetEntProp(iTrigger, Prop_Data, "m_bAllowIncap"));
	}
	
	bool bAllowGhost = false;
	if (HasEntProp(iTrigger, Prop_Data, "m_bAllowGhost"))
	{
		bAllowGhost = view_as<bool>(GetEntProp(iTrigger, Prop_Data, "m_bAllowGhost"));
	}
	
	int iFilter = -1;
	if (HasEntProp(iTrigger, Prop_Data, "m_hFilter"))
	{
		iFilter = GetEntPropEnt(iTrigger, Prop_Data, "m_hFilter");
	}
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClientEntireTeam(i, iEntireTeam, bAllowIncap, bAllowGhost) && PassTriggerFilter(i, iFilter))
		{
			iAliveCount++;
			
			if (InTrigger_Is(i, iTrigger))
			{
				iInTriggerCountOld++;
			}
		}
	}
	
	float 	flGameTime 		= GetGameTime();
	bool 	bCanOnTrigger 	= (flGameTime >= g_flTriggerNextTime[triggerid]);
	bool 	bOnTriggerFired;
	
	float 	vecTouchPos[3];
	
	char sModel[MAX_NAME_LENGTH];
	GetEntPropString(iTrigger, Prop_Data, "m_ModelName", sModel, sizeof(sModel));
	
	bool bHasBrushModel = (sModel[0] == '*');
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClientEntireTeam(i, iEntireTeam, bAllowIncap, bAllowGhost) && PassTriggerFilter(i, iFilter) && IsClientInTriggerOrigin(i, iTrigger, trigger_pos, trigger_ang, effMins, effMaxs, vecTouchPos, bIsAABB, bHasBrushModel))
		{
			g_vecTriggerTouchPos[triggerid] = vecTouchPos;
			
			iActivator = i;
			
			iInTriggerCount ++;
				
			if (!InTrigger_Is(i, iTrigger))
			{
				InTrigger_Add(i, iTrigger);
				
				CallHook(OutputName_OnStartTouch, iTrigger, iActivator);
			}
			
			if (bCanOnTrigger)
			{
				if (CallHook(OutputName_OnTrigger, iTrigger, iActivator))
				{
					bOnTriggerFired = true;
				}
			}
		}
		else if (InTrigger_Is(i, iTrigger))
		{
			InTrigger_Remove(i, iTrigger);
			
			iActivator = i;
			CallHook(OutputName_OnEndTouch, iTrigger, iActivator);
		}
	}
	
	if (iInTriggerCountOld != iInTriggerCount)
	{
		if (!iInTriggerCount)
		{
			CallHook(OutputName_OnEndTouchAll, iTrigger, iActivator);
		}
		
		if (!iInTriggerCountOld && iInTriggerCount)
		{
			CallHook(OutputName_OnStartTouchAll, iTrigger, iActivator);
		}
		
		if (iInTriggerCount > iInTriggerCountOld && iInTriggerCount == iAliveCount)
		{
			if (iEntireTeam)
			{
				CallHook(OutputName_OnEntireTeamStartTouch, iTrigger, iActivator);
			}
		}
		
		if (iInTriggerCountOld == iAliveCount && iInTriggerCount < iAliveCount)
		{
			if (iEntireTeam)
			{
				CallHook(OutputName_OnEntireTeamEndTouch, iTrigger, iActivator);
			}
		}
	}
	
	if (bOnTriggerFired)
	{
		float flWait = GetEntPropFloat(iTrigger, Prop_Data, "m_flWait");
		if (flWait < 0.0)
		{
			g_flTriggerNextTime[triggerid] = 9999999.0;
		}
		else
		{
			if (flWait < MIN_TRIGGER_INTERVAL)
			{
				flWait = MIN_TRIGGER_INTERVAL;
			}

			g_flTriggerNextTime[triggerid] = flGameTime + flWait;
		}
	}
	
	return true;
}

bool IsValidClientEntireTeam(int client, int team, int allowincap = true, bool allowghost = false)
{
	if (!IsValidClient(client))
	{
		return false;
	}
	
	if (!IsPlayerAlive(client))
	{
		return false;
	}
	
	int iClientTeam = GetClientTeam(client);
	
	if (!team)
	{
		if (iClientTeam != 2 && iClientTeam != 3)
		{
			return false;
		}
	}
	else if (iClientTeam != team)
	{
		return false;
	}
	
	if (!allowincap && iClientTeam == 2)
	{
		if (GetEntProp(client, Prop_Send, "m_isIncapacitated") != 0)
		{
			return false;
		}
	}
	
	if (!allowghost && iClientTeam == 3)
	{
		if (GetEntProp(client, Prop_Send, "m_isGhost") != 0)
		{
			return false;
		}
	}
	
	return true;
}

bool PassTriggerFilter(int iClient, int iFilter, int iDepth = 0)
{
	if (iFilter == -1 || iDepth > 5 || !IsEntityValid(iFilter))
	{
		return true;
	}

	char sClassname[MAX_NAME_LENGTH];
	GetEntityClassname(iFilter, sClassname, sizeof(sClassname));

	bool bResult = true;

	if (!strcmp(sClassname, "filter_activator_team"))
	{
		int iFilterTeam = GetEntProp(iFilter, Prop_Data, "m_iFilterTeam");
		bResult = (GetClientTeam(iClient) == iFilterTeam);
	}
	else if (!strcmp(sClassname, "filter_activator_name"))
	{
		char sFilterName[MAX_NAME_LENGTH];
		GetEntPropString(iFilter, Prop_Data, "m_iFilterName", sFilterName, sizeof(sFilterName));
		
		char sClientName[MAX_NAME_LENGTH];
		GetEntPropString(iClient, Prop_Data, "m_iName", sClientName, sizeof(sClientName));
		
		bResult = (!strcmp(sClientName, sFilterName, false));
	}
	else if (!strcmp(sClassname, "filter_activator_class"))
	{
		char sFilterClass[MAX_NAME_LENGTH];
		GetEntPropString(iFilter, Prop_Data, "m_iFilterClassname", sFilterClass, sizeof(sFilterClass));
		
		bResult = (!strcmp(sFilterClass, "player", false));
	}
	else if (!strcmp(sClassname, "filter_multi"))
	{
		int iFilterType = GetEntProp(iFilter, Prop_Data, "m_nFilterType");
		bool bHasAnySubFilter = false;

		bResult = (iFilterType == 0);

		for (int i = 0; i < 5; i++)
		{
			int iSubFilter = GetEntPropEnt(iFilter, Prop_Data, "m_hFilter", i);
			if (iSubFilter != -1 && IsEntityValid(iSubFilter))
			{
				bHasAnySubFilter = true;
				bool bSubResult = PassTriggerFilter(iClient, iSubFilter, iDepth + 1);

				if (iFilterType == 0)
				{
					if (!bSubResult)
					{
						bResult = false;
						break;
					}
				}
				else
				{
					if (bSubResult)
					{
						bResult = true;
						break;
					}
				}
			}
		}

		if (!bHasAnySubFilter)
		{
			return true;
		}
	}
	else
	{
		return true;
	}

	if (HasEntProp(iFilter, Prop_Data, "m_bNegated") && GetEntProp(iFilter, Prop_Data, "m_bNegated"))
	{
		bResult = !bResult;
	}

	return bResult;
}

bool CallHook(OutputID outputid, int iTrigger, int iActivator)
{
	bool 	bResult;
	Action 	tempAction = Plugin_Continue;
	
	int iRef = EntIndexToEntRef(iTrigger);
	
	char sOutput[MAX_NAME_LENGTH];
	GetTrigger_OutputName(outputid, sOutput);
	
	for (int i = 1; i <= MAX_HOOKS; i++)
	{
		if (g_iHookID[i])
		{
			if (g_iOutputID[i] == outputid && g_iRef[i] == iRef)
			{
				tempAction = Plugin_Continue;
				
				Call_StartFunction(g_hPlugin[i], g_func[i]);
				
				Call_PushString	(sOutput);
				Call_PushCell	(iTrigger);
				Call_PushCell	(iActivator);
				Call_PushFloat	(0.0);
				
				Call_Finish(tempAction);
				
				if (!g_bOnce[i])
				{
					bResult = true;
				}
				else
				{
					Hook_Remove(outputid, iRef, g_func[i], g_hPlugin[i]);
				}
				
				if (tempAction >= Plugin_Handled)
				{
					break;
				}
			}
		}
	}
	
	return bResult;
}

OutputID GetTrigger_OutputId(char[] sOutput)
{
	OutputID outputid = OutputName_None;
	
	if (!strcmp(sOutput, "OnTrigger"))
	{
		outputid = OutputName_OnTrigger;
	}
	else if (!strcmp(sOutput, "OnStartTouch"))
	{
		outputid = OutputName_OnStartTouch;
	}
	else if (!strcmp(sOutput, "OnStartTouchAll"))
	{
		outputid = OutputName_OnStartTouchAll;
	}
	else if (!strcmp(sOutput, "OnEndTouch"))
	{
		outputid = OutputName_OnEndTouch;
	}
	else if (!strcmp(sOutput, "OnEndTouchAll"))
	{
		outputid = OutputName_OnEndTouchAll;
	}
	else if (!strcmp(sOutput, "OnEntireTeamStartTouch"))
	{
		outputid = OutputName_OnEntireTeamStartTouch;
	}
	else if (!strcmp(sOutput, "OnEntireTeamEndTouch"))
	{
		outputid = OutputName_OnEntireTeamEndTouch;
	}
	
	return outputid;
}

void GetTrigger_OutputName(OutputID outputid, char sOutput[MAX_NAME_LENGTH])
{
	if (outputid == OutputName_OnTrigger)
	{
		strcopy(sOutput, sizeof(sOutput), "OnTrigger");
	}
	else if (outputid == OutputName_OnStartTouch)
	{
		strcopy(sOutput, sizeof(sOutput), "OnStartTouch");
	}
	else if (outputid == OutputName_OnStartTouchAll)
	{
		strcopy(sOutput, sizeof(sOutput), "OnStartTouchAll");
	}
	else if (outputid == OutputName_OnEndTouch)
	{
		strcopy(sOutput, sizeof(sOutput), "OnEndTouch");
	}
	else if (outputid == OutputName_OnEndTouchAll)
	{
		strcopy(sOutput, sizeof(sOutput), "OnEndTouchAll");
	}
	else if (outputid == OutputName_OnEntireTeamStartTouch)
	{
		strcopy(sOutput, sizeof(sOutput), "OnEntireTeamStartTouch");
	}
	else if (outputid == OutputName_OnEntireTeamEndTouch)
	{
		strcopy(sOutput, sizeof(sOutput), "OnEntireTeamEndTouch");
	}
}

void InTrigger_Add(int iActivator, int iTrigger)
{
	if (InTrigger_Is(iActivator, iTrigger))
	{
		return;
	}
	
	int iD = TriggerData_Get(EntIndexToEntRef(iTrigger));
	if (!iD)
	{
		return;
	}
	
	for (int i = 1; i <= MAX_ACTIVATORS; i++)
	{
		if (g_iActivator[iD][i] == iActivator)
		{
			return;
		}
	}
	
	for (int i = 1; i <= MAX_ACTIVATORS; i++)
	{
		if (!g_iActivator[iD][i])
		{
			g_iActivator[iD][i] = iActivator;
			
			break;
		}
	}
}

void InTrigger_Remove(int iActivator, int iTrigger)
{
	int iD = TriggerData_Get(EntIndexToEntRef(iTrigger));
	if (!iD)
	{
		return;
	}
		
	for (int i = 1; i <= MAX_ACTIVATORS; i++)
	{
		if (g_iActivator[iD][i] == iActivator)
		{
			g_iActivator[iD][i] = 0;
		}
	}
}

bool InTrigger_Is(int iActivator, int iTrigger)
{
	int iD = TriggerData_Get(EntIndexToEntRef(iTrigger));
	
	if (!iD)
	{
		return false;
	}
		
	for (int i = 1; i <= MAX_ACTIVATORS; i++)
	{
		if (g_iActivator[iD][i] == iActivator)
		{
			return true;
		}
	}
	
	return false;
}

void InTrigger_RemoveAll()
{
	for (int iD = 1; iD <= MAX_TRIGGERS; iD ++)
	{
		g_iTriggerRef[iD] = 0;
		
		for (int i = 1; i <= MAX_ACTIVATORS; i++)
		{
			g_iActivator[iD][i] = 0;
		}
	}
}

any native_IsClientInTrigger(Handle hPlugin, int numParams)
{
	int iClient = GetNativeCell(1);
	if (!IsValidClient(iClient))
	{
		return false;
	}
	
	int iTrigger = GetNativeCell(2);
	if (!IsEntityValid(iTrigger))
	{
		return false;
	}
	
	bool bHasPosParam = (numParams >= 3 && !IsNativeParamNullVector(3));

	if (InTrigger_Is(iClient, iTrigger))
	{
		if (bHasPosParam)
		{
			int iD = TriggerData_Get(EntIndexToEntRef(iTrigger));
			if (iD)
			{
				SetNativeArray(3, g_vecTriggerTouchPos[iD], 3);
			}
			else
			{
				float vecClientPos[3];
				GetClientAbsOrigin(iClient, vecClientPos);
				
				SetNativeArray(3, vecClientPos, 3);
			}
		}
		
		return true;
	}
	
	float trigger_pos[3], trigger_ang[3], effMins[3], effMaxs[3];
	
	GetEntPropVector(iTrigger, Prop_Data, "m_vecAbsOrigin", trigger_pos);
	GetEntPropVector(iTrigger, Prop_Data, "m_angAbsRotation", trigger_ang);
	
	GetEntPropVector(iTrigger, Prop_Data, "m_vecMins", effMins);
	GetEntPropVector(iTrigger, Prop_Data, "m_vecMaxs", effMaxs);
	
	bool bIsAABB = IsAABB(trigger_ang, effMins, effMaxs);
	
	char sModel[MAX_NAME_LENGTH];
	GetEntPropString(iTrigger, Prop_Data, "m_ModelName", sModel, sizeof(sModel));
	
	bool bHasBrushModel = (sModel[0] == '*');
	
	float vecTouchPos[3];
	
	bool bResult = IsClientInTriggerOrigin(iClient, iTrigger, trigger_pos, trigger_ang, effMins, effMaxs, vecTouchPos, bIsAABB, bHasBrushModel);
	
	if (bResult && bHasPosParam)
	{
		SetNativeArray(3, vecTouchPos, 3);
	}
	
	return bResult;
}

// Gemini (Google AI)
// === ПРОВЕРКА НА ВЫРОВНЕННОСТЬ ПО ОСЯМ (AABB: 0, 90, 180, 270 ГРАДУСОВ) ===
bool IsAABB(const float trigger_ang[3], float effMins[3], float effMaxs[3])
{
	bool bIsAABB = false;
	float boxMins[3], boxMaxs[3];
	boxMins = effMins;
	boxMaxs = effMaxs;
	
	if (FloatAbs(trigger_ang[0]) < 0.01 && FloatAbs(trigger_ang[2]) < 0.01)
	{
		float flRoundedYaw = float(RoundToNearest(trigger_ang[1]));
		if (FloatAbs(trigger_ang[1] - flRoundedYaw) < 0.01)
		{
			int iYaw = RoundToNearest(flRoundedYaw) % 360;
			if (iYaw < 0)
			{
				iYaw += 360;
			}

			if (iYaw == 0)
			{
				bIsAABB = true;
			}
			else if (iYaw == 180)
			{
				bIsAABB = true;
				effMins[0] = -boxMaxs[0];
				effMaxs[0] = -boxMins[0];
				effMins[1] = -boxMaxs[1];
				effMaxs[1] = -boxMins[1];
			}
			else if (iYaw == 90)
			{
				bIsAABB = true;
				effMins[0] = -boxMaxs[1];
				effMaxs[0] = -boxMins[1];
				effMins[1] = boxMins[0];
				effMaxs[1] = boxMaxs[0];
			}
			else if (iYaw == 270)
			{
				bIsAABB = true;
				effMins[0] = boxMins[1];
				effMaxs[0] = boxMaxs[1];
				effMins[1] = -boxMaxs[0];
				effMaxs[1] = -boxMins[0];
			}
		}
	}
	
	return bIsAABB;
}

// Gemini (Google AI)
bool IsClientInTriggerOrigin(int iClient, int iTrigger, const float trigger_pos[3], const float trigger_ang[3], const float boxMins[3], const float boxMaxs[3], float touch_pos[3], bool bIsAABB = false, bool bHasBrushModel = false)
{
	float client_pos[3], clMins[3], clMaxs[3];

	GetClientAbsOrigin(iClient, client_pos);
	GetClientMins(iClient, clMins);
	GetClientMaxs(iClient, clMaxs);

	// === 1. БЫСТРЫЙ ПУТЬ (AABB) ДЛЯ УГЛОВ 0, 90, 180, 270 ГРАДУСОВ ===
	if (bIsAABB)
	{
		float minX = (client_pos[0] + clMins[0] > trigger_pos[0] + boxMins[0]) ? (client_pos[0] + clMins[0]) : (trigger_pos[0] + boxMins[0]);
		float maxX = (client_pos[0] + clMaxs[0] < trigger_pos[0] + boxMaxs[0]) ? (client_pos[0] + clMaxs[0]) : (trigger_pos[0] + boxMaxs[0]);
		if (minX > maxX) return false;

		float minY = (client_pos[1] + clMins[1] > trigger_pos[1] + boxMins[1]) ? (client_pos[1] + clMins[1]) : (trigger_pos[1] + boxMins[1]);
		float maxY = (client_pos[1] + clMaxs[1] < trigger_pos[1] + boxMaxs[1]) ? (client_pos[1] + clMaxs[1]) : (trigger_pos[1] + boxMaxs[1]);
		if (minY > maxY) return false;

		float minZ = (client_pos[2] + clMins[2] > trigger_pos[2] + boxMins[2]) ? (client_pos[2] + clMins[2]) : (trigger_pos[2] + boxMins[2]);
		float maxZ = (client_pos[2] + clMaxs[2] < trigger_pos[2] + boxMaxs[2]) ? (client_pos[2] + clMaxs[2]) : (trigger_pos[2] + boxMaxs[2]);
		if (minZ > maxZ) return false;

		touch_pos[0] = (minX + maxX) * 0.5;
		touch_pos[1] = (minY + maxY) * 0.5;
		touch_pos[2] = (minZ + maxZ) * 0.5;

		if (!bHasBrushModel)
		{
			return true;
		}
	}
	else
	{
		// === 2. БЫСТРЫЙ ФИЛЬТР (BROAD-PHASE) ДЛЯ ПРОИЗВОЛЬНЫХ УГЛОВ ===
		float dx = trigger_pos[0] - client_pos[0];
		float dy = trigger_pos[1] - client_pos[1];
		float dz = trigger_pos[2] - client_pos[2];
		float distSq = dx*dx + dy*dy + dz*dz;

		float r1x = clMaxs[0] - clMins[0];
		float r1y = clMaxs[1] - clMins[1];
		float r1z = clMaxs[2] - clMins[2];
		float maxRadiusCl = (r1x*r1x + r1y*r1y + r1z*r1z);

		float r2x = boxMaxs[0] - boxMins[0];
		float r2y = boxMaxs[1] - boxMins[1];
		float r2z = boxMaxs[2] - boxMins[2];
		float maxRadiusBox = (r2x*r2x + r2y*r2y + r2z*r2z);

		float maxCombinedRadius = maxRadiusCl + maxRadiusBox + (2.0 * SquareRoot(maxRadiusCl * maxRadiusBox)); 
		if (distSq > maxCombinedRadius)
		{
			return false;
		}

		// === 3. ТОЧНЫЙ РАСЧЕТ SAT (NARROW-PHASE) ДЛЯ ПОВЕРНУТЫХ БОКСОВ ===
		float B[3][3];
		GetAngleVectors(trigger_ang, B[0], B[1], B[2]);
		ScaleVector(B[1], -1.0);

		float clCenter[3], clExtents[3], boxCenter[3], boxExtents[3];
		for (int i = 0; i < 3; i++) 
		{
			clCenter[i] = (clMaxs[i] + clMins[i]) * 0.5;
			clExtents[i] = (clMaxs[i] - clMins[i]) * 0.5;
			boxCenter[i] = (boxMaxs[i] + boxMins[i]) * 0.5;
			boxExtents[i] = (boxMaxs[i] - boxMins[i]) * 0.5;
		}

		float realAWorldCenter[3], realBWorldCenter[3];
		for (int i = 0; i < 3; i++) 
		{
			realAWorldCenter[i] = client_pos[i] + clCenter[i];
			realBWorldCenter[i] = trigger_pos[i] + boxCenter[0]*B[0][i] + boxCenter[1]*B[1][i] + boxCenter[2]*B[2][i];
		}

		float T[3];
		SubtractVectors(realBWorldCenter, realAWorldCenter, T);

		float absR[3][3];
		for (int i = 0; i < 3; i++) 
		{
			for (int j = 0; j < 3; j++) 
			{
				absR[i][j] = FloatAbs(B[j][i]) + 0.00001;
			}
		}

		float ra, rb;

		// Проверка 1..3
		for (int i = 0; i < 3; i++) 
		{
			ra = clExtents[i];
			rb = boxExtents[0]*absR[i][0] + boxExtents[1]*absR[i][1] + boxExtents[2]*absR[i][2];
			if (FloatAbs(T[i]) > ra + rb) return false;
		}

		// Проверка 4..6
		for (int i = 0; i < 3; i++) 
		{
			ra = clExtents[0]*absR[0][i] + clExtents[1]*absR[1][i] + clExtents[2]*absR[2][i];
			rb = boxExtents[i];
			float t_proj = T[0]*B[i][0] + T[1]*B[i][1] + T[2]*B[i][2];
			if (FloatAbs(t_proj) > ra + rb) return false;
		}

		// Кросс-продукты (7..15)
		ra = clExtents[1]*absR[2][0] + clExtents[2]*absR[1][0];
		rb = boxExtents[1]*absR[0][2] + boxExtents[2]*absR[0][1];
		if (FloatAbs(T[2]*B[0][1] - T[1]*B[0][2]) > ra + rb) return false;

		ra = clExtents[1]*absR[2][1] + clExtents[2]*absR[1][1];
		rb = boxExtents[0]*absR[0][2] + boxExtents[2]*absR[0][0];
		if (FloatAbs(T[2]*B[1][1] - T[1]*B[1][2]) > ra + rb) return false;

		ra = clExtents[1]*absR[2][2] + clExtents[2]*absR[1][2];
		rb = boxExtents[0]*absR[0][1] + boxExtents[1]*absR[0][0];
		if (FloatAbs(T[2]*B[2][1] - T[1]*B[2][2]) > ra + rb) return false;

		ra = clExtents[0]*absR[2][0] + clExtents[2]*absR[0][0];
		rb = boxExtents[1]*absR[1][2] + boxExtents[2]*absR[1][1];
		if (FloatAbs(T[0]*B[0][2] - T[2]*B[0][0]) > ra + rb) return false;

		ra = clExtents[0]*absR[2][1] + clExtents[2]*absR[0][1];
		rb = boxExtents[0]*absR[1][2] + boxExtents[2]*absR[1][0];
		if (FloatAbs(T[0]*B[1][2] - T[2]*B[1][0]) > ra + rb) return false;

		ra = clExtents[0]*absR[2][2] + clExtents[2]*absR[0][2];
		rb = boxExtents[0]*absR[1][1] + boxExtents[1]*absR[1][0];
		if (FloatAbs(T[0]*B[2][2] - T[2]*B[2][0]) > ra + rb) return false;

		ra = clExtents[0]*absR[1][0] + clExtents[1]*absR[0][0];
		rb = boxExtents[1]*absR[2][2] + boxExtents[2]*absR[2][1];
		if (FloatAbs(T[1]*B[0][0] - T[0]*B[0][1]) > ra + rb) return false;

		ra = clExtents[0]*absR[1][1] + clExtents[1]*absR[0][1];
		rb = boxExtents[0]*absR[2][2] + boxExtents[2]*absR[2][0];
		if (FloatAbs(T[1]*B[1][0] - T[0]*B[1][1]) > ra + rb) return false;

		ra = clExtents[0]*absR[1][2] + clExtents[1]*absR[0][2];
		rb = boxExtents[0]*absR[2][1] + boxExtents[1]*absR[2][0];
		if (FloatAbs(T[1]*B[2][0] - T[0]*B[2][1]) > ra + rb) return false;

		// Вычисляем ближайшую точку на повернутом триггере
		float d[3];
		SubtractVectors(realAWorldCenter, trigger_pos, d);

		touch_pos = trigger_pos;
		for (int i = 0; i < 3; i++)
		{
			float dist = GetVectorDotProduct(d, B[i]);
			if (dist > boxMaxs[i]) dist = boxMaxs[i];
			if (dist < boxMins[i]) dist = boxMins[i];

			touch_pos[0] += dist * B[i][0];
			touch_pos[1] += dist * B[i][1];
			touch_pos[2] += dist * B[i][2];
		}
	}

	// === 4. ТОЧНАЯ ПРОВЕРКА ГЕОМЕТРИИ БРАШ-МОДЕЛИ (*N) ДЛЯ СЛОЖНЫХ ФОРМ ===
	if (bHasBrushModel)
	{
		float end[3];
		end = client_pos;
		end[2] += 0.1;
		
		// tx to @gvazdas - IsPosTouchingTrigger (https://codeberg.org/gvazdas/l4d2_zombie_master/src/commit/4f2cc87516478ea812fddd0f44c5149474cbc3fa/left4dead2/addons/sourcemod/scripting/include/l4d2_zombie_master/hurt.inc)
		TR_ClipRayHullToEntity(client_pos, end, clMins, clMaxs, MASK_ALL, iTrigger);
		return (TR_DidHit() && TR_GetEntityIndex() == iTrigger);
	}

	return true;
}

bool IsValidClient(int iClient)
{
	if (iClient > 0  && iClient <= MaxClients)
	{
		if (IsClientInGame(iClient))
		{
			return true;
		}
	}
	return false;
}

bool IsEntityValid(int entity)
{
	if (entity && IsValidEntity(entity))
	{
		return true;
	}
	
	return false;
}
