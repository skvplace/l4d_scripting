/**
 * ========================================================================
 * Plugin [skvtools] survivorid
 * Creates and manages survivorid - the survivor's identifier
 * ========================================================================
 *
 * This program is free software; you can redistribute it and/or modify it under
 * the terms of the GNU General Public License, version 3.0, as published by the
 * Free Software Foundation.
 *
 * Using a client index in *Left 4 Dead* (L4D) and *Left 4 Dead 2* (L4D2) is highly 
 * unreliable, as the index can change during a round. An alternative is the userid, 
 * which provides a much more stable reference; however, if a player is replaced by 
 * a bot, most data—with the exception of the userid — is transferred to the bot. 
 * Furthermore, the range of possible userid values ​​is quite large, necessitating the 
 * use of custom functions to map them into a smaller array. In both scenarios, 
 * any plugin relying on these identifiers must track every transition or change. 
 * I followed this approach myself for a long time, until I realized that I was 
 * repeatedly performing the same tasks. I decided to optimize this process, which 
 * led to the creation of this plugin.
 *
 * How it works: A survivorid is essentially an array slot that stores a player's userid. 
 * The game defines team 2 as the "survivor" team; the plugin allocates an array slot 
 * for each player on this team. It automatically monitors player connections, 
 * disconnections, and team changes.
 * 
 * Consider a simple example: suppose you want to grant an item (such as a medkit) to a 
 * player after a certain delay. By using a survivorid instead of a client index, you 
 * ensure that the item will be received by either the player or the bot—even if the 
 * player leaves the game or disconnects before the item is granted—because their assigned 
 * array slot will simply be transferred to the bot. That’s all :)
 * 
 * This method only works effectively within a single round. When the map changes, all 
 * players disconnect and then reconnect with the same userid values; however, bots are 
 * re-created with entirely new userid values. I’ve tried various ways to carry over 
 * survivorid data across map changes, but I haven’t found a 100% reliable solution — 
 * especially when the player count is increased, which leads to duplicated character 
 * models, personalities, and other data. Perhaps someone else might have an idea on how 
 * to handle this.
 * 
 * I’ve named the functions to be intuitively similar to the stock API—for example, 
 * GetSurvivorUserId mirrors GetClientUserId, and GetSurvivorOfUserId mirrors GetClientOfUserId 
 * — to make them easy to use. Additionally, as of version 1.7, I’ve included a methodmap. 
 * You can view all available functions in skvtools_survivorid.inc.
**/

#pragma semicolon 1
#include <sourcemod>
#pragma newdecls required

#include <skvtools_survivorid>

public Plugin myinfo = 
{
	name 		= "[skvtools] l4d_survivorid",
	author 		= "Skv",
	description = "Creates and manages survivorid - the survivor's identifier",
	version 	= "1.7",
	url 		= "https://forums.alliedmods.net/showthread.php?p=2847142#post2847142"
}

int 	g_iUserId[MAX_SURVIVORID + 2];

public APLRes AskPluginLoad2(Handle plugin, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead && GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "Plugin only supports Left4Dead and Left4Dead2");
		return APLRes_SilentFailure;
	}
	
	CreateNative("GetSurvivorUserId", native_GetSurvivorUserId);
	CreateNative("GetSurvivorOfUserId", native_GetSurvivorOfUserId);
	
	CreateNative("GetClientSurvivorId", native_GetClientSurvivorId);
	CreateNative("GetClientOfSurvivorId", native_GetClientOfSurvivorId);
	
	return APLRes_Success;
}

public void OnPluginStart()
{
	HookEvent("player_team", Event_player_team, EventHookMode_Pre);
	
	HookEvent("player_bot_replace", Event_player_bot_replace, EventHookMode_Pre);
	HookEvent("bot_player_replace", Event_bot_player_replace, EventHookMode_Pre);
	
	RegConsoleCmd("sm_status", Cmd_status);
}

public Action Cmd_status(int iClient, int args)
{
	PrintToConsole(iClient, "# iSurvivorId name userid clientid");
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClient(i))
		{
			PrintToConsole(iClient, "# %d \"%N\" %d %d %s", GetClientSurvivorId(i), 
															i,
															GetClientUserId(i),
															i,
															IsFakeClient(i) ? "BOT":"");
		}
	}
	
	return Plugin_Handled;
}

public void OnMapStart()
{
	ClearAllSurvivorId();
}

public void OnMapEnd()
{
	ClearAllSurvivorId();
}

void Event_player_team(Handle event, const char[] name, bool dontBroadcast)
{
	int iClient = GetClientOfUserId(GetEventInt(event, "userid"));
	if (!IsValidClient(iClient)) {return;}
	
	if (IsFakeClient(iClient))
	{
		char sName[MAX_NAME_LENGTH];
		FormatEx(sName, sizeof(sName), "%N", iClient);
		
		if (StrContains(sName, "smoker", 	false) > -1 ||
			StrContains(sName, "boomer", 	false) > -1 ||
			StrContains(sName, "hunter", 	false) > -1 ||
			StrContains(sName, "charger", 	false) > -1 ||
			StrContains(sName, "jockey", 	false) > -1 ||
			StrContains(sName, "spitter", 	false) > -1 ||
			StrContains(sName, "tank", 		false) > -1)
		{
			return;
		}
	}
	
	int iOldTeam 	= GetEventInt(event, "oldteam");
	int iTeam 		= GetEventInt(event, "team");
		
	if (iOldTeam == 0 && iTeam == 2)
	{
		SetSurvivorID(iClient);
	}
		
	if (iTeam == 0)
	{
		int iSlot = RemoveSurvivorID(iClient);
		
		if (IsFakeClient(iClient))
		{
			for (int i = 1; i <= MaxClients; i ++)
			{
				if (IsValidClientTeam2(i) && !IsFakeClient(i))
				{
					if (!GetSurvivorID(i))
					{
						g_iUserId[iSlot] = GetClientUserId(i);
						
						break;
					}
				}
			}
		}
	}
}

void ClearAllSurvivorId()
{
	for (int i = 1; i <= MAX_SURVIVORID; i++)
	{
		g_iUserId[i] = 0;
	}
}

//бот заменил игрока
void Event_player_bot_replace(Handle event, const char[] name, bool dontBroadcast)
{
	int iClient = GetClientOfUserId(GetEventInt(event, "player"));
	if (!IsValidClient(iClient)) {return;}
	
	int iBot = GetClientOfUserId(GetEventInt(event, "bot"));
	if (!IsValidClient(iBot)) {return;}
	
	int iSurvivorId = GetSurvivorID(iClient);
	if (iSurvivorId)
	{	
		RemoveSurvivorID(iBot);
		
		g_iUserId[iSurvivorId] = GetClientUserId(iBot);
				
		return;
	}
	
	SetSurvivorID(iBot);
}

//игрок заменил бота
void Event_bot_player_replace(Handle event, const char[] name, bool dontBroadcast)
{
	int iClient = GetClientOfUserId(GetEventInt(event, "player"));
	if (!IsValidClient(iClient)) {return;}
	
	int iBot = GetClientOfUserId(GetEventInt(event, "bot"));
	if (!IsValidClient(iBot)) {return;}
	
	int iSurvivorId = GetSurvivorID(iBot);
	if (iSurvivorId)
	{	
		RemoveSurvivorID(iClient);

		g_iUserId[iSurvivorId] = GetClientUserId(iClient);
				
		return;
	}
	
	if (GetSurvivorID(iClient))
	{
		RemoveSurvivorID(iBot);
		return;
	}
	
	SetSurvivorID(iClient);
}

int SetSurvivorID(int client)
{
	if (GetSurvivorID(client))
	{
		return 0;
	}
	
	if (!IsValidClient(client))
	{
		return 0;
	}
		
	for (int i = 1; i <= MAX_SURVIVORID; i++)
	{
		if (!g_iUserId[i])
		{
			g_iUserId[i] = GetClientUserId(client);
						
			return i;
		}
	}
	
	return 0;
}

int GetSurvivorID(int client)
{
	if (!IsValidClient(client))
	{
		return 0;
	}
	
	int userid = GetClientUserId(client);
	
	for (int i = 1; i <= MAX_SURVIVORID; i++)
	{
		if (g_iUserId[i] == userid)
		{
			return i;
		}
	}
	
	return 0;
}

int RemoveSurvivorID(int client)
{
	if (!IsValidClient(client))
	{
		return 0;
	}
	
	int userid = GetClientUserId(client);
	
	for (int i = 1; i <= MAX_SURVIVORID; i++)
	{
		if (g_iUserId[i] == userid)
		{
			g_iUserId[i] = 0;
						
			return i;
		}
	}
	
	return 0;
}

int native_GetSurvivorUserId(Handle plugin, int numParams)
{
	if (numParams != 1)
	{
		return 0;
	}
	
	int iSurvivorId = GetNativeCell(1);
	
	for (int i = 1; i <= MAX_SURVIVORID; i++)
	{
		if (i == iSurvivorId)
		{
			return g_iUserId[i];
		}
	}
	
	return 0;
}

int native_GetSurvivorOfUserId(Handle plugin, int numParams)
{
	if (numParams != 1)
	{
		return 0;
	}
	
	int userid = GetNativeCell(1);
	
	for (int i = 1; i <= MAX_SURVIVORID; i++)
	{
		if (g_iUserId[i] && g_iUserId[i] == userid)
		{
			return i;
		}
	}
	
	return 0;
}

int native_GetClientSurvivorId(Handle plugin, int numParams)
{
	if (numParams != 1)
	{
		return 0;
	}
	
	int iClient = GetNativeCell(1);
	
	if (!IsValidClient(iClient))
	{
		return 0;
	}
	
	int userid = GetClientUserId(iClient);
	
	for (int i = 1; i <= MAX_SURVIVORID; i++)
	{
		if (g_iUserId[i] && g_iUserId[i] == userid)
		{
			return i;
		}
	}
	
	return 0;
}

int native_GetClientOfSurvivorId(Handle plugin, int numParams)
{
	if (numParams != 1)
	{
		return 0;
	}
	
	int iSurvivorId = GetNativeCell(1);
	
	for (int i = 1; i <= MAX_SURVIVORID; i++)
	{
		if (i == iSurvivorId)
		{
			return GetClientOfUserId(g_iUserId[i]);
		}
	}
	
	return 0;
}

/**
 * Проверяет клиента
 *
 * client 			- Client index.
 * return 			- true если client valid и false если нет
 */
bool IsValidClient(int client)
{
	if (client > 0  && client <= MaxClients)
	{
		if (IsClientInGame(client))
		{
			return true;
		}
	}
	
	return false;
}

/**
 * Проверяет клиента команды 2
 *
 * client 			- Client index.
 * return 			- true если client valid и false если нет
 */
bool IsValidClientTeam2(int client)
{
	if (IsValidClient(client))
	{
		if (GetClientTeam(client) == 2)
		{
			return true;
		}
	}
	
	return false;
}
