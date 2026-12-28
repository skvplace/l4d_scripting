/**
 * ========================================================================
 * Plugin [skvtools] l4d_rtimers
 * This plugin creates and manages timers linked to the in-game time GetGameTime via per-frame 
 * processing in OnGameFrame.
 * All Left 4 Dead and Left 4 Dead 2 game modes are currently supported.
 * ========================================================================
 *
 * This program is free software; you can redistribute it and/or modify it under
 * the terms of the GNU General Public License, version 3.0, as published by the
 * Free Software Foundation.
 * 
 * Unlike standard timers from timers.inc (which are tied to real server time), these timers are fully 
 * synchronized with gameplay and the entity I/O system: they automatically pause during game pauses, 
 * slow down during server tickrate drops or lag, and remain idle when the server is empty. 
 * This is ideal for synchronizing game events, animations, and logic with the map's I/O system, 
 * as well as for debugging short repeating timers.
 *
 * In addition, this timer handler provides several extra features not found in standard timers:
 * - pause and resume the timer;
 * - get the remaining time until it fires;
 * - get or set a new interval;
 * - add or subtract time from the interval;
 * - forcibly shift the fire time;
 * - get or change flags;
 * - get or overwrite the passed value;
 * - check the timer for validity;
 * - get the creation time of the timer.
 * 
 * All of these work properly with DataPack and any custom data.
 * 
 * Flags and intervals:
 * - All standard flags and carrying the timer over to the next map are supported.
 * - Added custom lifecycle flags:
 * - TIMER_FLAG_NO_ROUNDCHANGE deletes the timer on the round_end event
 * - TIMER_FLAG_NO_MAPTRANSIT deletes the timer on the map_transition event
 * - TIMER_FLAG_NO_FINALEWIN deletes the timer on the finale_win event
 * - TIMER_FLAG_ROUND_ONLY deletes the timer on any of the events listed above
 * - The default minimum fire interval is 0.033s (can be lowered to 0.01s in the source code if needed), which is faster than the standard 0.1s minimum.
 * 
 * Easy integration:
 * Usage is designed to be as close as possible to the standard SourceMod API. To migrate an existing 
 * plugin to l4d_rtimers, simply replace CreateTimer with RTimerCreate, CreateDataTimer with RTimerDataCreate,
 * and KillTimer with RTimerKill. A detailed description of each function is provided in skvtools_rtimers.inc 
 * (a methodmap is also implemented), and a test plugin with examples is included.
 * (I easily migrated over 80 of my own plugins (around 470 timers!) to this system using simple 
 * search-and-replace — the entire process took less than 30 minutes)
 * 
 * Support and compatibility:
 * - Added a syntax highlighting file for Notepad++ to the archive.
 * - All Left 4 Dead and Left 4 Dead 2 game modes are supported (other games have not been tested).
 * - Supports SourceMod 1.13 (7304+) - thanks to @Localia (https://forums.alliedmods.net/member.php?u=304569) 
 * and @Dragokas (https://forums.alliedmods.net/member.php?u=282667).
 * - Supports safe deletion via CloseHandle, delete, or RTimerKill.
 * - The plugin is fully compatible with version 2.0 and does not require recompiling dependent plugins.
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
	version 	= "3.0",
	url 		= "https://forums.alliedmods.net/showthread.php?p=2842880#post2842880"
}

bool 		g_bErrorCreate;
bool 		g_bErrorDelete;

#define 	MIN_INTERVAL 			0.033 	// minimum timer operation interval
#define 	MAX_RTIMERS   			2048 	// sets the maximum number of timers that can run simultaneously

Handle 		g_hTimer				[MAX_RTIMERS + 1];
Handle 		g_hPlugin				[MAX_RTIMERS + 1];
Function 	g_Func					[MAX_RTIMERS + 1];
Function 	g_FuncClose				[MAX_RTIMERS + 1];
float 		g_flCreateTime			[MAX_RTIMERS + 1];
float 		g_flFireTime			[MAX_RTIMERS + 1];
float 		g_flInterval			[MAX_RTIMERS + 1];
any 		g_aValue				[MAX_RTIMERS + 1];
int 		g_iFlags				[MAX_RTIMERS + 1];
int 		g_iPause				[MAX_RTIMERS + 1];

int 		g_iUserID				[MAXPLAYERS + 1];

bool 		g_bServerEmpty;

bool 		g_bThinkActive;
float 		g_flNextThinkTime;
float 		g_flLastThinkTime;

int 		g_iCount;
int 		g_iCountFree;
int 		g_iFree					[MAX_RTIMERS + 1];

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
	HookEvent("round_end", 			Event_round_end, 		EventHookMode_PostNoCopy);
	HookEvent("map_transition", 	Event_map_transition, 	EventHookMode_PostNoCopy);
	HookEvent("finale_win", 		Event_finale_win,		EventHookMode_PostNoCopy);
	
	HookEvent("player_connect", 	Event_player_connect);
	HookEvent("player_disconnect", 	Event_player_disconnect);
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
	
	float flInterval = GetNativeCell(1);
	if (flInterval < MIN_INTERVAL)
	{
		flInterval = MIN_INTERVAL;
	}
	
	float flGameTime = GetGameTime();
	
	int i = GetFreeTimerID();
	if (i && g_hTimer[i] == null)
	{
		g_Func			[i] = GetNativeFunction(2);
		
		g_flCreateTime	[i] = flGameTime;
		g_flFireTime	[i] = flGameTime + flInterval - 0.001;
		g_flInterval	[i] = flInterval;
		
		g_aValue		[i] = GetNativeCell(3);
		g_iFlags		[i] = GetNativeCell(4);
		
		g_FuncClose		[i] = GetNativeFunction(5);
		g_hTimer		[i] = GetNativeCell(6);
		g_hPlugin		[i] = GetNativeCell(7);
		
		if (!g_bThinkActive)
		{
			g_bThinkActive 		= true;
			g_flNextThinkTime 	= 0.0;
			g_flLastThinkTime 	= flGameTime;
		}
		
		g_bErrorCreate = false;
		
		return true;
	}
	
	//ThrowNativeError(429, "\"Attempt to create a timer, timerid %d is in use.\"", i);
	return false;
}

int GetFreeTimerID()
{
	if (g_iCount < 1)
	{
		g_iCount = 1;
	}
	
	int i;
	
	if (g_iCountFree > 0)
	{
		i = g_iFree[g_iCountFree];
		g_iCountFree --;
	}
	else
	{
		i = g_iCount;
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
	
	return i;
}

any native_RTimerGetRemaining(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return 0.0;
	}
	
	return g_flFireTime[i] - GetGameTime();
}

any native_RTimerGetTime(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return 0.0;
	}
	
	return g_flCreateTime[i];
}

any native_RTimerGetInterval(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return 0.0;
	}
	
	return g_flInterval[i];
}

any native_RTimerGetFlags(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return -1;
	}
	
	return g_iFlags[i];
}

any native_RTimerSetFlags(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return false;
	}
	
	g_iFlags[i] = GetNativeCell(2);
	return true;
}

any native_RTimerGetValue(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return 0;
	}
	
	return g_aValue[i];
}

any native_RTimerAddInterval(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return false;
	}
	
	float flValue = GetNativeCell(2);
	if (flValue <= 0.0)
	{
		ThrowNativeError(429, "\"The added value (%.02f) is less than 0.\"", flValue);		
		return false;
	}
	
	g_flFireTime[i] += flValue;
	g_flInterval[i] += flValue;
				
	return true;
}

any native_RTimerSubInterval(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return false;
	}
	
	float flValue = GetNativeCell(2);
	if (flValue < 0.0)
	{
		ThrowNativeError(429, "\"The subtrahend value (%.02f) is less than 0.\"", flValue);
		return false;
	}
	
	if (flValue > g_flInterval[i])
	{
		flValue = g_flInterval[i];
	}
	
	g_flInterval[i] -= flValue;
	g_flFireTime[i] -= flValue;
			
	return true;
}

any native_RTimerSetInterval(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return false;
	}
	
	float flInterval = GetNativeCell(2);
	if (flInterval < 0.0)
	{
		ThrowNativeError(429, "\"The new interval (%.02f) cannot be a negative number.\"", flInterval);
		return false;
	}

	if (flInterval < MIN_INTERVAL)
	{
		flInterval = MIN_INTERVAL;
	}
	
	g_flFireTime[i] = g_flFireTime[i] - g_flInterval[i] + flInterval;
	g_flInterval[i] = flInterval;
							
	return true;
}

any native_RTimerValueSet(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return false;
	}
	
	g_aValue[i] = GetNativeCell(2);
	return true;
}

any native_TriggerRTimer(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return -1;
	}
	
	return RTimerFire(i, GetNativeCell(2));
}

any native_RTimerShift(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return false;
	}
	
	g_flFireTime[i] = GetGameTime() + view_as<float>(GetNativeCell(2)) - 0.001;
							
	return true;
}

any native_RTimerPause(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return false;
	}
	
	g_iPause[i] = GetNativeCell(2);
	return true;
}

any native_RTimerRemove(Handle plugin, int numParams)
{
	int i = RTimerGetId(GetNativeCell(1));
	if (!i)
	{
		return false;
	}
	
	RTimerDelete(i);
	return true;
}

any native_RTimerIsValid(Handle plugin, int numParams)
{
	return (RTimerGetId(GetNativeCell(1)) != 0);
}

int RTimerGetId(Handle timer)
{
	if (timer == null)
	{
		return 0;
	}
	
	for (int i = 1; i <= g_iCount; i++)
	{
		if (g_hTimer[i] == timer)
		{
			return i;
		}
	}
	
	return 0;
}

public void OnGameFrame()
{
	if (g_bServerEmpty || !g_bThinkActive || g_iCount <= 0)
	{
		return;
	}
	
	float flGameTime = GetGameTime();
	if (flGameTime < g_flNextThinkTime)
	{
		return;
	}
	
	float flDelta = flGameTime - g_flLastThinkTime;
	
	g_flLastThinkTime = flGameTime;
	g_flNextThinkTime = flGameTime + MIN_INTERVAL - 0.001;
	
	bool bHasActiveTimers = false;
	g_bInFire = true;
	
	for (int i = 1; i <= g_iCount; i++)
	{
		if (g_hTimer[i] != null)
		{
			if (IsValidHandle(g_hTimer[i]))
			{
				bHasActiveTimers = true;
				
				if (g_iPause[i])
				{
					g_flFireTime[i] += flDelta;
				}
				else if (g_flFireTime[i] <= flGameTime)
				{
					RTimerFire(i);
				}
			}
			else
			{
				RTimerClearId(i);
			}
		}
	}
	
	g_bInFire = false;
	
	if (g_bNeedCompact)
	{
		g_bNeedCompact = false;
		RTimers_Optim();
	}
	
	if (!bHasActiveTimers)
	{
		g_bThinkActive 		= false;
		g_flNextThinkTime 	= 0.0;
		
		g_iCount 		= 0;
		g_iCountFree 	= 0;
	}
}

int RTimerFire(int i, bool reset = true)
{
	if (g_bServerEmpty)
	{
		RTimerDelete(i);
		return -1;
	}
	
	Action actResult 	= Plugin_Continue;
	Handle hTimer = g_hTimer[i];
	
	if (IsValidPlugin(g_hPlugin[i]) && g_Func[i] != INVALID_FUNCTION)
	{
		Call_StartFunction(g_hPlugin[i], g_Func[i]);
		Call_PushCell(g_hTimer[i]);
		Call_PushCell(g_aValue[i]);
		Call_Finish(actResult);
	}
	else
	{
		RTimerDelete(i);
		return -1;
	}
	
	i = RTimerGetId(hTimer);
	if (!i)
	{
		return view_as<int>(Plugin_Stop);
	}
	
	if ((g_iFlags[i] & TIMER_REPEAT) && actResult != Plugin_Stop && g_flInterval[i] > 0.0)
	{
		if (reset)
		{
			g_flFireTime[i] = GetGameTime() + g_flInterval[i] - 0.001;
		}
			
		return view_as<int>(actResult);
	}
	
	RTimerDelete(i);
	return view_as<int>(Plugin_Stop);
}

void RTimerDelete(int i)
{
	if (IsValidPlugin(g_hPlugin[i]) && g_FuncClose[i] != INVALID_FUNCTION && g_hTimer[i] != null)
	{
		Call_StartFunction(g_hPlugin[i], g_FuncClose[i]);
		Call_PushCell(g_hTimer[i]);
		Call_PushCell(g_aValue[i]);
		Call_PushCell(g_iFlags[i]);
		Call_Finish();
	}
	
	RTimerClearId(i);
}

bool IsValidPlugin(Handle plugin)
{
	if (plugin == null)
	{
		return false;
	}
	
	return (GetPluginStatus(plugin) == Plugin_Running);
}

void Event_round_end(Handle event, const char[] name, bool dontBroadcast)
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

public void OnMapInit(const char[] mapName)
{
	if (g_iCount > 0)
	{
		float flGameTime = GetGameTime();
		
		for (int i = 1; i <= g_iCount; i++)
		{
			if (g_hTimer[i] != null)
			{
				g_flFireTime	[i] += flGameTime;
				g_flCreateTime	[i] += flGameTime;
			}
		}
		
		g_bThinkActive 		= true;
		g_flNextThinkTime 	= 0.0;
		g_flLastThinkTime 	= flGameTime;
	}
}

public void OnMapEnd()
{
	g_bThinkActive = false;
	g_flNextThinkTime = 0.0;
	
	Delete_RTimers(TIMER_FLAG_NO_MAPCHANGE | TIMER_FLAG_ROUND_ONLY);
	
	if (g_bServerEmpty)
	{
		return;
	}
	
	float flGameTime = GetGameTime();
	
	for (int i = 1; i <= g_iCount; i++)
	{
		if (g_hTimer[i] != null)
		{
			if (g_flFireTime[i] > flGameTime)
			{
				g_flFireTime[i] -= flGameTime;
			}
			else
			{
			   g_flFireTime[i] = 0.0;
			}

			g_flCreateTime[i] -= flGameTime;

			if (!(g_iFlags[i] & TIMER_REPEAT))
			{
				g_flInterval[i] = g_flFireTime[i];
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
			LogError("\"RTimers_Optim: The array size is not sufficient, MAX_RTIMERS must be at least %d\"", g_iCount);
						
			g_bErrorDelete = true;
		}
	}
}

void RTimerClearId(int i, bool count_available = true)
{
	if (count_available && g_hTimer[i] != null)
	{
		g_iCountFree ++;
		g_iFree[g_iCountFree] = i;
	}
	
	g_hTimer		[i] = null;
	g_hPlugin		[i] = null;
	g_Func			[i] = INVALID_FUNCTION;
	g_FuncClose 	[i] = INVALID_FUNCTION;
	
	g_flCreateTime	[i] = 0.0;
	g_flFireTime	[i] = 0.0;
	g_flInterval	[i] = 0.0;
	
	g_aValue		[i] = 0;
	g_iFlags		[i] = 0;
	g_iPause		[i] = 0;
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

void Event_player_connect(Handle event, const char[] name, bool dontBroadcast)
{
	if (GetEventInt(event, "bot"))
	{
		return;
	}
	
	g_bServerEmpty = false;
	SetUserConnect(GetEventInt(event, "userid"));
}

void Event_player_disconnect(Handle event, const char[] name, bool dontBroadcast)
{
	SetUserDisconnect(GetEventInt(event, "userid"));
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_iUserID[i])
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
