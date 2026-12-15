/**
 * ========================================================================
 * Plugin [skvtools] l4d_rtimers
 * The plugin creates and manages timers that are active only during gameplay (round).
 * All Left 4 Dead and Left 4 Dead 2 game modes are currently supported.
 * ========================================================================
 *
 * This program is free software; you can redistribute it and/or modify it.
 *
**/

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>

#include <skvtools_rtimers>

public Plugin myinfo = 
{
	name 		= "[skvtools] l4d_rtimers",
	author 		= "Skv",
	description = "Creates and manages timers that are active only during round",
	version 	= "2.3",
	url 		= "https://forums.alliedmods.net/showthread.php?p=2842880#post2842880"
}

bool 		g_bErrorCreate;
bool 		g_bErrorDelete;

#define 	NAME_RTIMER 				"skvtools_rtimer"
#define 	MIN_INTERVAL 				0.033 // minimum timer operation flInterval >= 0.01
#define 	MIN_CREATE_TIME 			1.21 // 1.09...1.20 <= MIN_CREATE_TIME (On one of my servers the minimum time was 1.09 and on the other 1.2, so I took the maximum with a margin of 1.21)
#define 	MAX_RTIMERS   				512 // sets the maximum number of timers that can run simultaneously

Handle 		g_hTimer					[MAX_RTIMERS + 1];
Handle 		g_hPlugin					[MAX_RTIMERS + 1];
Function 	g_Func						[MAX_RTIMERS + 1];
Function 	g_FuncClose					[MAX_RTIMERS + 1];
float 		g_flCreateTime				[MAX_RTIMERS + 1];
float 		g_flFireTime				[MAX_RTIMERS + 1];
float 		g_flInterval				[MAX_RTIMERS + 1];
any 		g_aValue					[MAX_RTIMERS + 1];
int 		g_iFlags					[MAX_RTIMERS + 1];
int 		g_iPause					[MAX_RTIMERS + 1];

int 		g_iUserID					[MAXPLAYERS + 1];

bool 		g_bServerEmpty;

int 		g_iTimerEntity;

int 		g_iCount;
int 		g_iCountFree;
int 		g_iFree						[MAX_RTIMERS + 1];

bool 		g_bInFire;
bool 		g_bNeedCompact;

public APLRes AskPluginLoad2(Handle plugin, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead && GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "Plugin only supports Left4Dead and Left4Dead 2");
		return APLRes_SilentFailure;
	}
	
	CreateNative("CreateRTimer",		native_CreateRTimer);
	
	CreateNative("RTimerIsValid",		native_RTimerIsValid);
		
	CreateNative("TriggerRTimer", 		native_TriggerRTimer);
	CreateNative("RTimerPause", 		native_RTimerPause);
	CreateNative("RTimerRemove", 		native_RTimerRemove);
	
	CreateNative("RTimerGetRemaining", 	native_RTimerGetRemaining);
	CreateNative("RTimerGetTime", 		native_RTimerGetTime);
	
	CreateNative("RTimerGetInterval", 	native_RTimerGetInterval);
	CreateNative("RTimerSetInterval", 	native_RTimerSetInterval);
	
	CreateNative("RTimerGetFlags", 		native_RTimerGetFlags);
	CreateNative("RTimerSetFlags", 		native_RTimerSetFlags);
	
	CreateNative("RTimerGetValue", 		native_RTimerGetValue);
	CreateNative("RTimerValueSet", 		native_RTimerValueSet);
		
	CreateNative("RTimerAddInterval", 	native_RTimerAddInterval);
	CreateNative("RTimerSubInterval", 	native_RTimerSubInterval);
	CreateNative("RTimerShift", 		native_RTimerShift);
		
	return APLRes_Success;
}

public void OnPluginStart()
{
	HookEvent("round_end", 				Event_round_end, 		EventHookMode_PostNoCopy);
	HookEvent("map_transition", 		Event_map_transition, 	EventHookMode_PostNoCopy);
	HookEvent("finale_win", 			Event_finale_win,		EventHookMode_PostNoCopy);
	
	HookEvent("player_connect", 		Event_player_connect);
	HookEvent("player_disconnect", 		Event_player_disconnect);
}

public void OnNotifyPluginUnloaded(Handle plugin)
{
	for (int i = 1; i <= g_iCount; i++)
	{
		if (g_hTimer[i] != null && g_hPlugin[i] == plugin)
		{
			RTimerClearId(i);
		}
	}
}

any native_CreateRTimer(Handle plugin, int numParams)
{
	if (g_bServerEmpty)
	{
		return false;
	}
	
	float flInterval 	= GetNativeCell(1);
	if (flInterval < MIN_INTERVAL)
	{
		flInterval = MIN_INTERVAL;
	}
	
	float flGameTime = GetGameTime();
	
	if (!IsRtimerSpawn())
	{
		if ((flGameTime < MIN_CREATE_TIME && (flGameTime + flInterval) < (MIN_CREATE_TIME + MIN_INTERVAL)) || !RTimerSpawn())
		{
			ThrowNativeError(429, "\"Attempt to create a timer outside of a round with interval %.02f!\"", GetNativeCell(1));
			return false;
		}
	}
	
	int iD = GetFreeTimerID();
	if (iD && g_hTimer[iD] == null)
	{
		g_Func			[iD] = GetNativeFunction(2);
		
		g_flCreateTime	[iD] = flGameTime;
		
		g_flFireTime	[iD] = flGameTime + flInterval;
		g_flInterval	[iD] = flInterval;
		
		g_aValue		[iD] = GetNativeCell(3);
		g_iFlags		[iD] = GetNativeCell(4);
		
		g_FuncClose		[iD] = GetNativeFunction(5);
		g_hTimer		[iD] = GetNativeCell(6);
		g_hPlugin		[iD] = GetNativeCell(7);
		
		g_bErrorCreate 	= false;
		
		return true;
	}
	
	return false;
}

int GetFreeTimerID()
{
	if (g_iCount < 1)
	{
		g_iCount = 1;
	}
	
	int iD;
	
	if (g_iCountFree > 0)
	{
		iD = g_iFree[g_iCountFree];
		g_iCountFree --;
	}
	else
	{
		iD = g_iCount;
		g_iCount ++;
	}
	
	if (g_iCount > MAX_RTIMERS)
	{
		g_iCount = MAX_RTIMERS;
				
		if (!g_bErrorCreate)
		{
			ServerCommand("sm_dump_handles addons/sourcemod/logs/error_creatertimer.txt");
			ThrowNativeError(429, "\"native_CreateRTimer: The array size is not sufficient, MAX_RTIMERS must be at least %d\"", g_iCount);
					
			g_bErrorCreate = true;
		}
			
		return 0;
	}
	
	return iD;
}

any native_RTimerGetRemaining(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return 0.0;
	}
	
	return g_flFireTime[iD] - GetGameTime();
}

any native_RTimerGetTime(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return 0.0;
	}
	
	return g_flCreateTime[iD];
}

any native_RTimerGetInterval(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return 0.0;
	}
	
	return g_flInterval[iD];
}

any native_RTimerGetFlags(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return -1;
	}
	
	return g_iFlags[iD];
}

any native_RTimerSetFlags(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return false;
	}
	
	g_iFlags[iD] = GetNativeCell(2);
	
	return true;
}

any native_RTimerGetValue(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return 0;
	}
	
	return g_aValue[iD];
}

any native_RTimerAddInterval(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return false;
	}
	
	float flValue = GetNativeCell(2);
	if (flValue <= 0.0)
	{
		ThrowNativeError(429, "\"The added value (%.02f) is less than 0.\"", flValue);		
		return false;
	}
	
	g_flFireTime[iD] += flValue;
	g_flInterval[iD] += flValue;
				
	return true;
}

any native_RTimerSubInterval(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return false;
	}
	
	float flValue = GetNativeCell(2);
	if (flValue < 0.0)
	{
		ThrowNativeError(429, "\"The subtrahend value (%.02f) is less than 0.\"", flValue);
		return false;
	}
	
	if (flValue > g_flInterval[iD])
	{
		flValue = g_flInterval[iD];
	}
	
	g_flInterval[iD] -= flValue;
	g_flFireTime[iD] -= flValue;
			
	return true;
}

any native_RTimerSetInterval(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return false;
	}
	
	float flInterval 	= GetNativeCell(2);
	if (flInterval < 0.0)
	{
		ThrowNativeError(429, "\"The new flInterval (%.02f) cannot be a negative number.\"", flInterval);
		return false;
	}

	if (flInterval < MIN_INTERVAL)
	{
		flInterval = MIN_INTERVAL;
	}
	
	g_flFireTime[iD] = g_flFireTime[iD] - g_flInterval[iD] + flInterval;
	g_flInterval[iD] = flInterval;
							
	return true;
}

any native_RTimerValueSet(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return false;
	}
	
	any value = GetNativeCell(2);
		
	g_aValue[iD] = value;
	
	return true;
}

any native_TriggerRTimer(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return -1;
	}
	
	return RTimerFire(iD, GetNativeCell(2));
}

any native_RTimerShift(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return false;
	}
	
	g_flFireTime[iD] = GetGameTime() + view_as<float>(GetNativeCell(2)) - 0.001;
							
	return true;
}

any native_RTimerPause(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return false;
	}
	
	g_iPause[iD] = GetNativeCell(2);
	
	return true;
}

any native_RTimerRemove(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return false;
	}
	
	RTimerDelete(iD);
			
	return true;
}

any native_RTimerIsValid(Handle plugin, int numParams)
{
	int iD = RTimerGetId(GetNativeCell(1));
	if (!iD)
	{
		return false;
	}
	
	return true;
}

int RTimerGetId(Handle timer)
{
	if (timer == null)
	{
		return 0;
	}
	
	for (int iD = 1; iD <= g_iCount; iD++)
	{
		if (g_hTimer[iD] == timer)
		{
			return iD;
		}
	}
	
	return 0;
}

int RTimerSpawn()
{
	if (IsRtimerSpawn())
	{
		return 0;
	}
	
	g_iTimerEntity = -1;
	
	int iEntity = CreateEntityByName("logic_timer");
	if (iEntity == -1)
	{
		return 0;
	}
	
	DispatchKeyValue(iEntity, "targetname", NAME_RTIMER);
	DispatchKeyValue(iEntity, "StartDisabled", "0");
	
	DispatchKeyValue(iEntity, "UseRandomTime", "0");
	DispatchKeyValueFloat(iEntity, "RefireTime", MIN_INTERVAL); // 0.1
		
	DispatchSpawn(iEntity);
	
	g_iTimerEntity = iEntity;
	
	HookSingleEntityOutput(iEntity, "OnTimer", OnTimer);
	HookSingleEntityOutput(iEntity, "OnKilled", OnKilled);
	
	return iEntity;
}

bool IsRtimerSpawn()
{
	char buffer[MAX_NAME_LENGTH];
	
	int iD = -1;
	while ((iD = FindEntityByClassname(iD, "logic_timer")) != -1)
	{
		GetEntPropString(iD, Prop_Data, "m_iName", buffer, sizeof(buffer));
		if (!strcmp(buffer, NAME_RTIMER))
		{
			return true;
		}
	}
	
	return false;
}

void OnKilled(char [] output, int timer, int activator, float delay)
{
	if (g_bServerEmpty)
	{
		return;
	}
		
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
		{
			RequestFrame(RTimerSpawn);
			return;
		}
	}
}

public void OnEntityCreated(int iEntity, const char [] classname)
{
	if (!strcmp(classname, "logic_auto"))
	{
		HookSingleEntityOutput(iEntity, "OnMapSpawn", OnHook_logic_auto);
	}
}

void OnHook_logic_auto(char [] output, int caller, int activator, float delay)
{
	if (g_bServerEmpty)
	{
		return;
	}
	
	RTimerSpawn();
}

void OnTimer(char [] output, int timer, int activator, float delay)
{
	if (g_bServerEmpty)
	{
		return;
	}
	
	float flGameTime = GetGameTime();
	
	for (int iD = 1; iD <= g_iCount; iD ++)
	{
		if (g_hTimer[iD] != null)
		{
			if (IsValidHandle(g_hTimer[iD]))
			{
				if (g_flFireTime[iD] <= flGameTime)
				{
					RTimerFire(iD);
				}
				else
				{
					if (g_iPause[iD])
					{
						g_flFireTime[iD] += MIN_INTERVAL;
					}
				}
			}
			else
			{
				RTimerClearId(iD);
			}
		}
	}
	
	g_bInFire = false;
	
	if (g_bNeedCompact)
	{
		g_bNeedCompact = false;
		RTimers_Optim();
	}
}

int RTimerFire(int iD, bool reset = true)
{
	if (g_bServerEmpty)
	{
		RTimerDelete(iD);
		return -1;
	}
	
	Action actResult 	= Plugin_Continue;
	Handle hTimer 		= g_hTimer[iD];
	
	if (IsValidPlugin(g_hPlugin[iD]) && g_Func[iD] != INVALID_FUNCTION)
	{
		Call_StartFunction(g_hPlugin[iD], g_Func[iD]);
		Call_PushCell(g_hTimer[iD]);
		Call_PushCell(g_aValue[iD]);
		Call_Finish(actResult);
	}
	else
	{
		RTimerDelete(iD);
		return -1;
	}
	
	iD = RTimerGetId(hTimer);
	if (!iD)
	{
		return view_as<int>(Plugin_Stop);
	}
	
	if ((g_iFlags[iD] & TIMER_REPEAT) && actResult != Plugin_Stop && g_flInterval[iD] > 0.0)
	{
		if (reset)
		{
			g_flFireTime[iD] = GetGameTime() + g_flInterval[iD];
		}
			
		return actResult;
	}
	
	RTimerDelete(iD);
	
	return view_as<int>(Plugin_Stop);
}

void RTimerDelete(int iD)
{
	if (IsValidPlugin(g_hPlugin[iD]) && g_FuncClose[iD] && g_hTimer[iD] != null)
	{
		Call_StartFunction(g_hPlugin[iD], g_FuncClose[iD]);
		Call_PushCell(g_hTimer[iD]);
		Call_PushCell(g_aValue[iD]);
		Call_PushCell(g_iFlags[iD]);
		Call_Finish();
	}
	
	RTimerClearId(iD);
}

bool IsValidPlugin(Handle plugin)
{
	if (plugin == null)
	{
		return false;
	}
	
	return (GetPluginStatus(plugin) == Plugin_Running);
}

void Event_round_end(Handle event, const char [] name, bool dontBroadcast)
{
	Delete_RTimers(TIMER_FLAG_NO_ROUNDCHANGE);
}

void Event_map_transition(Handle event, const char[] name, bool dontBroadcast)
{
	Delete_RTimers(TIMER_FLAG_NO_MAPTRANSIT);
}

void Event_finale_win(Handle event, const char[] name, bool dontBroadcast)
{
	Delete_RTimers(TIMER_FLAG_NO_FINALEWIN);
}

public void OnMapEnd()
{
	if (g_iTimerEntity && IsValidEntity(g_iTimerEntity))
	{
		UnhookSingleEntityOutput(g_iTimerEntity, "OnTimer", OnTimer);
		UnhookSingleEntityOutput(g_iTimerEntity, "OnKilled", OnKilled);
	}
	
	Delete_RTimers(TIMER_FLAG_NO_MAPCHANGE | TIMER_FLAG_ROUND_ONLY);
	
	g_iTimerEntity = -1;
	
	if (g_bServerEmpty)
	{
		return;
	}
	
	float flGameTime = GetGameTime();
	
	for (int iD = 1; iD <= g_iCount; iD ++)
	{
		if (g_hTimer[iD] != null && g_flFireTime[iD] > flGameTime)
		{
			g_flFireTime[iD] 	-= flGameTime;
			g_flCreateTime[iD] 	-= flGameTime;
							
			if (!(g_iFlags[iD] & TIMER_REPEAT))
			{
				g_flInterval[iD] = g_flFireTime[iD];
			}
		}
	}
}

void Delete_RTimers(int flags)
{
	for (int i = 1; i <= g_iCount; i++)
	{
		if (g_hTimer[i] != null)
		{
			if (!flags || (g_iFlags[i] & flags))
			{
				RTimerDelete(i);
			}
		}
	}
	
	if (!flags)
	{
		g_iCount = 0;
		g_iCountFree = 0;
		
		g_bErrorCreate = false;
		g_bErrorDelete = false;
		g_bNeedCompact = false;
		
		for (int i = 1; i <= MAX_RTIMERS; i++)
		{
			g_iFree[i] = 0;
			RTimerClearId(i, false);
		}
		
		return;
	}
	
	if (g_bInFire)
	{
		g_bNeedCompact = true;
		return;
	}
	
	RTimers_Optim();
}

void RTimers_Optim()
{
	g_iCountFree = 0;
	
	for (int i = 1; i <= MAX_RTIMERS; i++)
	{
		g_iFree[i] = 0;
	}
	
	int iTimerID[MAX_RTIMERS + 1];
	int iSize;
	
	for (int i = 1; i <= g_iCount; i++)
	{
		if (g_hTimer[i] != null)
		{
			iSize++;
			iTimerID[iSize] = i;
		}
	}
	
	g_iCount = iSize;
	
	int iRef;
	
	for (int i = 1; i <= g_iCount; i++)
	{
		iRef = iTimerID[i];
		
		if (i != iRef)
		{
			g_hTimer		[i] = g_hTimer		[iRef];
			g_hPlugin		[i] = g_hPlugin		[iRef];
			g_Func			[i] = g_Func		[iRef];
			g_FuncClose 	[i] = g_FuncClose	[iRef];
			
			g_flCreateTime	[i] = g_flCreateTime[iRef];
			g_flFireTime	[i] = g_flFireTime	[iRef];
			g_flInterval	[i] = g_flInterval	[iRef];
			
			g_aValue		[i] = g_aValue		[iRef];
			g_iFlags		[i] = g_iFlags		[iRef];
			g_iPause		[i] = g_iPause		[iRef];
						
			RTimerClearId(iRef, false);
		}
	}
	
	g_iCount++;
	
	if (g_iCount > MAX_RTIMERS)
	{
		g_iCount = MAX_RTIMERS;
			
		if (!g_bErrorDelete)
		{
			ServerCommand("sm_dump_handles addons/sourcemod/logs/error_deletertimer.txt");
			LogError("\"Compact_RTimers: The array size is not sufficient, MAX_RTIMERS must be at least %d\"", g_iCount);
						
			g_bErrorDelete = true;
		}
	}
}

void RTimerClearId(int iD, bool count_available = true)
{
	if (count_available && g_hTimer[iD] != null)
	{
		g_iCountFree ++;
		g_iFree[g_iCountFree] = iD;
	}
	
	g_hTimer		[iD] = null;
	
	g_hPlugin		[iD] = null;
	g_Func			[iD] = INVALID_FUNCTION;
	g_FuncClose 	[iD] = INVALID_FUNCTION;
	
	g_flCreateTime	[iD] = 0.0;
	g_flFireTime	[iD] = 0.0;
	g_flInterval	[iD] = 0.0;
	
	g_aValue		[iD] = 0;
	g_iFlags		[iD] = 0;
	g_iPause		[iD] = 0;
}

public void OnClientPostAdminCheck(int client)
{
	if (IsFakeClient(client))
	{
		return;
	}
	
	g_bServerEmpty = false;
	
	SetUserConnect(GetClientUserId(client));
}

void Event_player_connect(Handle event, const char [] name, bool dontBroadcast)
{
	if (GetEventInt(event, "bot"))
	{
		return;
	}
	
	g_bServerEmpty = false;
	
	SetUserConnect(GetEventInt(event, "userid"));
}

void Event_player_disconnect(Handle event, const char [] name, bool dontBroadcast)
{
	SetUserDisconnect(GetEventInt(event, "userid"));
	
	for (int iD = 1; iD <= MaxClients; iD++)
	{
		if (g_iUserID[iD])
		{
			return;
		}
	}
	
	if (g_bServerEmpty)
	{
		return;
	}
	
	g_bServerEmpty = true;
		
	Delete_RTimers(0);
}

bool SetUserConnect(int userid)
{
	if (GetUserSlot(userid))
	{
		return false;
	}
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!g_iUserID[i])
		{
			g_iUserID[i] = userid;
			return true;
		}
	}
	
	return false;
}

bool SetUserDisconnect(int userid)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_iUserID[i] == userid)
		{
			g_iUserID[i] = 0;
			return true;
		}
	}
	
	return false;
}

int GetUserSlot(int userid)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_iUserID[i] == userid)
		{
			return i;
		}
	}

	return 0;
}
