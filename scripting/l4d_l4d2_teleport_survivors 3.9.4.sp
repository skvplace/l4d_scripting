/**
 * ========================================================================
 * Plugin [L4D/L4D2] Teleport survivors
 * Teleportation of belated survivors.
 * ========================================================================
 *
 * This program is free software; you can redistribute it and/or modify it under
 * the terms of the GNU General Public License, version 3.0, as published by the
 * Free Software Foundation.
 *
 * This plugin teleports late players to elevators, shelters, and rescue vehicles. 
 * Other incapacitated players die.
 * 
 * Teleportation of lagging players is activated in the following cases:
 * - when pressing the elevator button
 * - when closing the shelter door
 * - when entering the rescue vehicle
 * 
 * Teleportation is activated when the minimum number of players, as defined by the 
 * corresponding variable, is reached. A countdown timer is started, after which the 
 * players are transported and the elevator is started or the safe room door is closed. 
 * If the number of players falls below this variable or all players are present, 
 * teleportation is cancelled.
 * The plugin can teleport lagging bots with a configurable search distance and check interval.
 * 
 * Starting with version 2.8, new functions have been added to the plugin:
 * 
 * "ts_teleport_bot_countdown 0" - the ability to remove the countdown for bots 
 * (move them immediately), if only bots remain outside (not counting incapacitated players), 
 * by default the countdown is enabled (value 1)
 * "ts_teleport_bot_help" - if a player is incapacitated or hanging on a ledge, the 
 * nearest free bot will move to the player after this number of seconds; 0 - disabled.
 * "ts_teleport_bot_threat" - if the player is under attack, the nearest free bot will 
 * move to the player after this number of seconds; 0 - disabled.
 * "ts_teleport_bot_threat_distance" - if bots are further than this distance when 
 * under attack or when help is needed, they will be moved.
 * "ts_teleport_plugin_enabled" - allowing you to enable and disable the plugin. 
 * Changes take effect after restarting the map.
 * "ts_teleport_gamemode_supported" - allowing the plugin to be enabled based on game 
 * modes by listing them. Default values: "coop, realism, mutation, survival". 
 * Changes take effect after restarting the map.
 * 
 * The plugin automatically searches for all required dependencies and will work on all 
 * standard maps, including expansions. An exception will be made for maps with an unusual 
 * ending, such as in the "Sacrifice" campaign.
 * "ts_teleport_countdown_escape_vehicle" - after this number of seconds, the vehicle will 
 * leave the location.
 * Starting with version 3.8, bots can teleport to active respawn locations (new convar 
 * ts_teleport_bot_rescue) and to players who have been attacked by a boomer 
 * (controlled by the existing convar ts_teleport_bot_threat).
**/

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>

#include <skvtools_gamestart>
#include <skvtools_survivorid>
#include <skvtools_rtimers>

public Plugin myinfo = 
{
	name 		= "[L4D] Teleport survivors",
	author 		= "Skv",
	description = "Teleports belated survivors to elevators, shelters, and rescue vehicles",
	version 	= "3.9.4",
	url 		= "https://forums.alliedmods.net/showthread.php?p=2841063#post2841063"
}

#define MAX_ENTITIES						4096

#define TRIGGER_SAFEROOM_NAME 				"ts_trigger_saferoom"
#define TRIGGER_ELEVATOR_NAME 				"ts_trigger_elevator"
#define TRIGGER_ESCAPE_NAME 				"ts_trigger_escape"
#define TRIGGER_DOORWAY_NAME				"ts_trigger_doorway"

#define FILE_BUTTON_TRIGGER 				"addons/sourcemod/data/ts_button_triggers.txt"
#define FILE_ESCAPE_ENABLER 				"addons/sourcemod/data/ts_escape_enabler.txt"

char 	gs_model_trigger[] 					= "models/props_street/garbage_can.mdl";

float 	gv_pos_teleport[3];

bool 	gb_mission_lost;
bool 	gb_finale_win;
bool 	gb_vehicle_ready;

Handle 	gt_EscapeVehicle_Countdown;
Handle 	gt_Force_PlayerSuicide				[MAX_SURVIVORID + 1];
Handle 	gt_OnTrigger;
Handle 	gt_Teleport;
Handle 	gt_TimerThreat						[MAX_SURVIVORID + 1];
Handle 	gt_BotHelps							[MAX_SURVIVORID + 1];
Handle 	gt_TimerRescue						[MAX_SURVIVORID + 1];

ConVar 	gc_teleport_countdown_elevator;
ConVar 	gc_teleport_countdown_escape;
ConVar 	gc_teleport_countdown_escape_mode;
ConVar 	gc_teleport_countdown_escape_vehile;
ConVar 	gc_teleport_countdown_saferoom;
ConVar 	gc_teleport_percent;
ConVar 	gc_teleport_percent_bot;
ConVar 	gc_teleport_bot_countdown;
ConVar 	gc_teleport_bot_distance;
ConVar 	gc_teleport_bot_interval;
ConVar 	gc_teleport_bot_rescue;
ConVar 	gc_teleport_bot_threat;
ConVar 	gc_teleport_bot_help;
ConVar 	gc_teleport_bot_threat_distance;
ConVar 	gc_teleport_plugin_enabled;
ConVar 	gc_teleport_gamemode_supported;
ConVar 	gc_teleport_admin_inside;
ConVar 	gc_teleport_admin_wait;

bool 	gb_plugin_enabled;
bool 	gb_eventhook;

float 	gf_teleport_bot_interval;
float 	gf_teleport_bot_threat_distance;
float 	gf_teleport_bot_threat_distance_max;

int 	gi_teleport_countdown;
int 	gi_countdown_escape_vehile;

Handle 	gk_button_triggers;
Handle 	gk_escape_enabler;

#define MAX_ESCAPE_DATA 					8 
int 	gi_escape_trigger_hammerid			[MAX_ESCAPE_DATA + 1];

int 	gi_gather_percent;

int 	gi_help_owner						[MAX_SURVIVORID + 1]; // bot
int 	gi_help_target						[MAX_SURVIVORID + 1]; // player

float 	gv_pos_opener[3];

public APLRes AskPluginLoad2(Handle plugin, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead && GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "Plugin only supports Left4Dead & Left4dead2");
		return APLRes_SilentFailure;
	}
			
	return APLRes_Success;
}

public void OnPluginStart()
{
	gc_teleport_countdown_elevator 		= CreateConVar("ts_teleport_countdown_elevator", 		"5", 	"Countdown to teleportation to the elevators. 0 - is disabled", _, true, 0.0, true, 240.0);
	gc_teleport_countdown_escape 		= CreateConVar("ts_teleport_countdown_escape", 			"15", 	"Countdown to teleportation to escape. 0 - is disabled", _, true, 0.0, true, 240.0);
	gc_teleport_countdown_escape_mode 	= CreateConVar("ts_teleport_countdown_escape_mode", 	"1", 	"Countdown mode to teleport for escape.", _, true, 1.0, true, 3.0);
	gc_teleport_countdown_escape_vehile = CreateConVar("ts_teleport_countdown_escape_vehicle", 	"15",	 "Countdown to rescue transport departure.", _, true, 5.0, true, 240.0);
	gc_teleport_countdown_saferoom 		= CreateConVar("ts_teleport_countdown_saferoom", 		"10", 	"Countdown to teleportation to saferoom. 0 - is disabled", _, true, 0.0, true, 240.0);
	gc_teleport_percent 				= CreateConVar("ts_teleport_percent", 					"50", 	"Percentage of survivors required for activation", _, true, 1.0, true, 100.0);
	gc_teleport_percent_bot 			= CreateConVar("ts_teleport_percent_bot", 				"0", 	"The percentage of teleportation should take into account bots.", _, true, 0.0, true, 1.0);
	gc_teleport_bot_interval 			= CreateConVar("ts_teleport_bot_interval", 				"30", 	"What interval in seconds should I scan for lagging bots?. If less than 1, then disabled", _, true, 0.0, true, 240.0); 
	gc_teleport_bot_distance			= CreateConVar("ts_teleport_bot_distance", 				"1500", "If the bots are further than this distance, they will be moved", _, true, 500.0, true, 3000.0); 
	gc_teleport_bot_rescue				= CreateConVar("ts_teleport_bot_rescue", 				"2.0", 	"When a survivor calls for help from the rescue room, the bot teleports after this number of seconds. 0 - is disabled", _, true, 0.0, true, 15.0);
	gc_teleport_bot_threat				= CreateConVar("ts_teleport_bot_threat", 				"2.0", 	"Bot movement time when threatened. 0 - is disabled", _, true, 0.0, true, 15.0);
	gc_teleport_bot_help				= CreateConVar("ts_teleport_bot_help", 					"2.0", 	"Bot movement time when need help. 0 - is disabled", _, true, 0.0, true, 15.0);
	gc_teleport_bot_threat_distance		= CreateConVar("ts_teleport_bot_threat_distance", 		"300", 	"If the bots are further than this distance, they will be moved", _, true, 300.0, true, 2000.0); 
	gc_teleport_bot_countdown			= CreateConVar("ts_teleport_bot_countdown", 			"0", 	"Enables the teleportation countdown for bots. If 0, bots are teleported without a countdown.", _, true, 0.0, true, 1.0); 
	gc_teleport_plugin_enabled			= CreateConVar("ts_teleport_plugin_enabled", 			"1", 	"Enables plugin", _, true, 0.0, true, 1.0);
	
	gc_teleport_gamemode_supported 		= CreateConVar("ts_teleport_gamemode_supported", 		"coop, realism, mutation, survival", "Set supported game modes");
	
	gc_teleport_admin_inside 			= CreateConVar("ts_teleport_admin_inside", 				"1", 	"If the administrator is inside, can the other parameters be ignored?", _, true, 0.0, true, 1.0);
	gc_teleport_admin_wait 				= CreateConVar("ts_teleport_admin_wait", 				"1", 	"If the administrator is far away, do need to wait for them?", _, true, 0.0, true, 1.0);
	
	
	SetConVarFlags(gc_teleport_countdown_elevator, 		GetConVarFlags(gc_teleport_countdown_elevator) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_countdown_escape, 		GetConVarFlags(gc_teleport_countdown_escape) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_countdown_escape_mode, 	GetConVarFlags(gc_teleport_countdown_escape_mode) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_countdown_saferoom, 		GetConVarFlags(gc_teleport_countdown_saferoom) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_percent, 				GetConVarFlags(gc_teleport_percent) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_percent_bot, 			GetConVarFlags(gc_teleport_percent_bot) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_bot_interval, 			GetConVarFlags(gc_teleport_bot_interval) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_bot_distance, 			GetConVarFlags(gc_teleport_bot_distance) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_bot_rescue, 				GetConVarFlags(gc_teleport_bot_rescue) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_bot_threat, 				GetConVarFlags(gc_teleport_bot_threat) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_bot_threat, 				GetConVarFlags(gc_teleport_bot_threat) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_bot_help, 				GetConVarFlags(gc_teleport_bot_help) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_bot_threat_distance, 	GetConVarFlags(gc_teleport_bot_threat_distance) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_bot_countdown, 			GetConVarFlags(gc_teleport_bot_countdown) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_plugin_enabled, 			GetConVarFlags(gc_teleport_plugin_enabled) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_gamemode_supported, 		GetConVarFlags(gc_teleport_gamemode_supported) & ~FCVAR_NOTIFY);
	
	
	SetConVarFlags(gc_teleport_admin_inside, 			GetConVarFlags(gc_teleport_admin_inside) & ~FCVAR_NOTIFY);
	SetConVarFlags(gc_teleport_admin_wait, 			GetConVarFlags(gc_teleport_admin_wait) & ~FCVAR_NOTIFY);
	
	AutoExecConfig(true, "teleport_survivors");
	LoadTranslations("teleport_survivors.phrases");
	
	gb_plugin_enabled = GetConVarBool(gc_teleport_plugin_enabled);
	
	if (gb_plugin_enabled)
	{
		char gamemode_supported[PLATFORM_MAX_PATH];
		GetConVarString(gc_teleport_gamemode_supported, gamemode_supported, sizeof(gamemode_supported));
		
		char gamemode[MAX_NAME_LENGTH];
		GetConVarString(FindConVar("mp_gamemode"), gamemode, sizeof(gamemode));
		if (StrContains(gamemode_supported, gamemode) == -1)
		{
			gb_plugin_enabled = false;
		}
	}
}

public void OnAllPluginsLoaded()
{
	if (!LibraryExists("[skvtools] l4d_gamestart"))
	{
		SetFailState("The library [skvtools] l4d_gamestart was not found!");
	}
}

public void OnMapInit(const char[] mapName)
{
	gb_plugin_enabled = GetConVarBool(gc_teleport_plugin_enabled);
	
	if (gb_plugin_enabled)
	{
		char gamemode_supported[MAX_NAME_LENGTH];
		GetConVarString(gc_teleport_gamemode_supported, gamemode_supported, sizeof(gamemode_supported));
		
		char gamemode[MAX_NAME_LENGTH];
		GetConVarString(FindConVar("mp_gamemode"), gamemode, sizeof(gamemode));
			
		if (StrContains(gamemode_supported, gamemode) == -1)
		{
			gb_plugin_enabled = false;
			LogMessage("The plugin is disabled because mp_gamemode is not supported!");
		}
	}
	else
	{
		LogMessage("The plugin is disabled because ts_teleport_plugin_enabled is 0");
	}
	
	if (!gb_plugin_enabled)
	{
		Events_RemoveHooks();
		return;
	}
	
	Events_SetHooks();
	
	Search_Trigger();
}

public void OnMapStart()
{
	PrecacheModel(gs_model_trigger);
}

void Events_SetHooks()
{
	if (gb_eventhook)
	{
		return;
	}
	
	gb_eventhook = true;
	
	HookEvent("finale_win",  				Event_finale_win);
	HookEvent("finale_vehicle_ready", 		Event_finale_vehicle_ready);
	
	HookEvent("player_hurt",  				Event_player_hurt);
	HookEvent("player_incapacitated", 		Event_player_need_help);
	HookEvent("player_ledge_grab", 			Event_player_need_help);
	HookEvent("revive_success", 			Event_revive_success);
		
	HookEvent("lunge_pounce", 				Event_player_attacked);
	HookEvent("tongue_grab", 				Event_player_attacked);
	HookEvent("player_now_it", 				Event_player_attacked);
		
	HookEvent("pounce_end", 				Event_player_released);
	HookEvent("pounce_stopped", 			Event_player_released);
	HookEvent("tongue_release", 			Event_player_released);
	HookEvent("tongue_pull_stopped", 		Event_player_released);
	
	HookEvent("survivor_call_for_help", 	Event_survivor_call_for_help);
	HookEvent("survivor_rescued", 			Event_survivor_rescued);
	
	if (GetEngineVersion() == Engine_Left4Dead2)
	{
		HookEvent("charger_pummel_start", 	Event_player_attacked);
		HookEvent("jockey_ride", 			Event_player_attacked);
			
		HookEvent("charger_pummel_end", 	Event_player_released);
		HookEvent("jockey_ride_end", 		Event_player_released);
	}
}

void Events_RemoveHooks()
{
	if (!gb_eventhook)
	{
		return;
	}
	
	gb_eventhook = false;
	
	UnhookEvent("finale_win",  				Event_finale_win);
	UnhookEvent("finale_vehicle_ready", 	Event_finale_vehicle_ready);
	
	UnhookEvent("player_hurt",  			Event_player_hurt);
	UnhookEvent("player_incapacitated", 	Event_player_need_help);
	UnhookEvent("player_ledge_grab", 		Event_player_need_help);
	UnhookEvent("revive_success", 			Event_revive_success);
		
	UnhookEvent("lunge_pounce", 			Event_player_attacked);
	UnhookEvent("tongue_grab", 				Event_player_attacked);
	UnhookEvent("player_now_it", 			Event_player_attacked);
		
	UnhookEvent("pounce_end", 				Event_player_released);
	UnhookEvent("pounce_stopped", 			Event_player_released);
	UnhookEvent("tongue_release", 			Event_player_released);
	UnhookEvent("tongue_pull_stopped", 		Event_player_released);
	
	UnhookEvent("survivor_call_for_help", 	Event_survivor_call_for_help);
	UnhookEvent("survivor_rescued", 		Event_survivor_rescued);
	
	if (GetEngineVersion() == Engine_Left4Dead2)
	{
		UnhookEvent("charger_pummel_start", Event_player_attacked);
		UnhookEvent("jockey_ride", 			Event_player_attacked);
			
		UnhookEvent("charger_pummel_end", 	Event_player_released);
		UnhookEvent("jockey_ride_end", 		Event_player_released);
	}
}

public void OnGameplayStart(int stage)
{
	if (stage != 5)
	{
		return;
	}
	
	gb_finale_win 		= false;
	gb_vehicle_ready 	= false;
	
	gb_plugin_enabled = GetConVarBool(gc_teleport_plugin_enabled);
	
	if (gb_plugin_enabled)
	{
		char gamemode_supported[PLATFORM_MAX_PATH];
		GetConVarString(gc_teleport_gamemode_supported, gamemode_supported, sizeof(gamemode_supported));
		
		char gamemode[MAX_NAME_LENGTH];
		GetConVarString(FindConVar("mp_gamemode"), gamemode, sizeof(gamemode));
		if (StrContains(gamemode_supported, gamemode) == -1)
		{
			gb_plugin_enabled = false;
		}
	}
	
	if (!gb_plugin_enabled)
	{
		return;
	}
	
	gb_mission_lost = false;
	
	Delete_Timers();
	
	gf_teleport_bot_interval = GetConVarFloat(gc_teleport_bot_interval);
	if (gf_teleport_bot_interval >= 1.0)
	{
		RTimerCreate(gf_teleport_bot_interval, SearchFarBots, _, TIMER_REPEAT | TIMER_FLAG_ROUND_ONLY);
	}
	
	gf_teleport_bot_threat_distance = GetConVarFloat(gc_teleport_bot_threat_distance);
	GetConVarBounds(gc_teleport_bot_threat_distance, ConVarBound_Upper, gf_teleport_bot_threat_distance_max);
	
	int entity;
	
	if (GetConVarInt(gc_teleport_countdown_elevator))
	{	
		int i = -1;
		while ((i = FindEntityByClassname(i, "func_button")) != -1)
		{
			Search_ButtonTriggers(i);
		}
	}
	
	if (GetConVarInt(gc_teleport_countdown_saferoom))
	{
		Search_SafeDoor();
	}
	
	if (GetConVarInt(gc_teleport_countdown_escape))
	{
		if (FindEntityByClassname(-1, "info_changelevel") != -1)
		{
			return;
		}
		
		int escape_mode = GetConVarInt(gc_teleport_countdown_escape_mode);
		
		for (int i = 1; i <= MAX_ESCAPE_DATA; i++)
		{
			if (gi_escape_trigger_hammerid[i])
			{
				entity = FindEntityByHammerid(gi_escape_trigger_hammerid[i]);
				if (IsEntityValid(entity))
				{
					if (escape_mode == 1)
					{
						HookSingleEntityOutput(entity, "OnTrigger", OnStartTouch_Escape);
					}
					else if (escape_mode >= 2)
					{
						Search_EscapeTriggers(entity);
						HookSingleEntityOutput(entity, "OnEntireTeamStartTouch", OnEntireTeamStartTouch_Escape);
					}
				}
			}
		}
	}
}

void OnPressed(const char[] output, int button, int activator, float delay)
{
	Teleport_Cancel();
	
	RTimerKill(gt_OnTrigger);
	
	UnhookSingleEntityOutput(button, "OnPressed", OnPressed);
}

void OnUseLocked(const char[] output, int button, int client, float delay)
{
	if (!IsValidClientTeam2Alive(client))
	{
		return;
	}
	
	int countdown = GetConVarInt(gc_teleport_countdown_elevator);
	if (countdown <= 0)
	{
		return;
	}
	
	int trigger = GetTriggerOfButton(button);
	if (!trigger)
	{
		char targetname_button[MAX_NAME_LENGTH]; 
		GetEntPropString(button, Prop_Data, "m_iName", targetname_button, sizeof(targetname_button));
		
		LogError("OnUseLocked: trigger is no found, button name %s", targetname_button);
		return;
	}
	
	int disabled = GetEntProp(trigger, Prop_Data, "m_bDisabled");
	if (disabled)
	{
		return;
	}
	
	UnhookSingleEntityOutput(button, output, OnUseLocked);
	
	GetClientAbsOrigin(client, gv_pos_teleport);
	gv_pos_teleport[2] += 10.0;
	
	RTimerKill(gt_OnTrigger);
	
	DataPack pack;
	
	gt_OnTrigger = RTimerDataCreate(2.0, OnTrigger, pack, TIMER_REPEAT | TIMER_FLAG_ROUND_ONLY);
	
	WritePackCell(pack, EntIndexToEntRef(trigger));
	WritePackCell(pack, countdown);
}

void OnStartTouch_SafeRoom(const char[] output, int trigger, int client, float delay)
{
	if (!IsValidClientTeam2Alive(client))
	{
		return;
	}
	
	char targetname[MAX_NAME_LENGTH]; 
	GetEntPropString(trigger, Prop_Data, "m_iName", targetname, sizeof(targetname));
	
	int countdown = GetConVarInt(gc_teleport_countdown_saferoom);
	if (countdown <= 0)
	{
		return;
	}
	
	UnhookSingleEntityOutput(trigger, output, OnStartTouch_SafeRoom);
	
	float pos_entity[3];
	GetEntPropVector(trigger, Prop_Data, "m_vecOrigin", pos_entity);
	
	GetClientAbsOrigin(client, gv_pos_teleport);
	gv_pos_teleport[2] += 10.0;
	
	float ang[3];
	
	ang[0] = 0.0;
	ang[1] = GetAngleOrigin(gv_pos_teleport, pos_entity);
	ang[2] = 0.0;
	
	MovePos_Forward(gv_pos_teleport, ang, 50.0);
		
	RTimerKill(gt_OnTrigger);
	
	DataPack pack;
	
	gt_OnTrigger = RTimerDataCreate(2.0, OnTrigger, pack, TIMER_REPEAT | TIMER_FLAG_ROUND_ONLY);
	
	WritePackCell(pack, EntIndexToEntRef(trigger));
	WritePackCell(pack, countdown);
}

void OnFullyClosed(char [] output, int safedoor, int client, float delay)
{
	if (!IsValidClientTeam2Alive(client))
	{
		return;
	}
	
	int countdown = GetConVarInt(gc_teleport_countdown_saferoom);
	if (countdown <= 0)
	{
		return;
	}
	
	int trigger;
	
	char targetname[MAX_NAME_LENGTH];
	
	int i = -1;
	while ((i = FindEntityByClassname(i, "trigger_multiple")) != -1)
	{
		GetEntPropString(i, Prop_Data, "m_iName", targetname, sizeof(targetname));
		if (!strcmp(targetname, TRIGGER_SAFEROOM_NAME))
		{
			trigger = i;
			break;
		}
	}
	
	if (!trigger)
	{
		LogError("%s: trigger is no found", output);
		return;
	}
	
	if (!gv_pos_opener[0] && !gv_pos_opener[1] && !gv_pos_opener[2])
	{
		return;
	}
	
	UnhookSingleEntityOutput(safedoor, output, OnFullyClosed);
	
	float pos_door[3];
	GetEntPropVector(safedoor, Prop_Data, "m_vecAbsOrigin", pos_door);
	
	float ang_door[3];
	GetEntPropVector(safedoor, Prop_Data, "m_angRotation", ang_door);
	
	ang_door[0] = 0.0;
	ang_door[1] += 90.0;
	ang_door[2] = 0.0;
		
	float vMaxs[3], vMins[3];
			
	GetEntPropVector(safedoor, Prop_Send, "m_vecMaxs", vMaxs);
	GetEntPropVector(safedoor, Prop_Send, "m_vecMins", vMins);
		
	float distance = (vMins[1] * (-1) + vMaxs[1]) * 0.5;
		
	MovePos_Forward(pos_door, ang_door, distance);
	
	pos_door[2] += vMins[2];
	pos_door[2] += (vMins[2] * (-1) + vMaxs[2]) * 0.1; // 0.36
	
	GetEntPropVector(safedoor, Prop_Data, "m_angRotation", ang_door);
	
	gv_pos_teleport = pos_door;	
	MovePos_Forward(gv_pos_teleport, ang_door, 15.0);
	
	if (IsVisibleOrigin(gv_pos_teleport, gv_pos_opener, safedoor))
	{
		GetEntPropVector(safedoor, Prop_Data, "m_angRotation", ang_door);
		
		ang_door[0] = 0.0;
		
		if (ang_door[1] < 0.0)
		{
			ang_door[1] += 180.0;
		}
		else
		{
			ang_door[1] -= 180.0;
		}
		
		ang_door[2] = 0.0;
		
		gv_pos_teleport = pos_door;
		MovePos_Forward(gv_pos_teleport, ang_door, 15.0);
		
		if (IsVisibleOrigin(gv_pos_teleport, gv_pos_opener, safedoor))
		{
			float vec[3];
			gv_pos_opener 	= vec;
			gv_pos_teleport = vec;
			
			return;
		}
	}
	
	MovePos_Forward(gv_pos_teleport, ang_door, 75.0);
	
	RTimerKill(gt_OnTrigger);
	
	if (!IsOriginInSafeRoom(gv_pos_teleport))
	{
		float vec[3];
		gv_pos_opener 	= vec;
		gv_pos_teleport = vec;
		
		return;
	}
	
	DataPack pack;
	
	gt_OnTrigger = RTimerDataCreate(2.0, OnTrigger, pack, TIMER_REPEAT | TIMER_FLAG_ROUND_ONLY);
	
	WritePackCell(pack, EntIndexToEntRef(trigger));
	WritePackCell(pack, countdown);
}

bool IsOriginInSafeRoom(float vOrigin[3])
{
	int entity = FindEntityByClassname(-1, "info_changelevel");
	if (!IsEntityValid(entity))
	{
		return false;
	}
	
	float vMins[3];
	GetEntPropVector(entity, Prop_Data, "m_vecMins", vMins);
	
	float vMaxs[3];
	GetEntPropVector(entity, Prop_Data, "m_vecMaxs", vMaxs);
	
	if (vOrigin[0] >= vMins[0] &&
		vOrigin[0] <= vMaxs[0] &&
		vOrigin[1] >= vMins[1] &&
		vOrigin[1] <= vMaxs[1] &&
		vOrigin[2] >= vMins[2] &&
		vOrigin[2] <= vMaxs[2])
	{
		return true;
	}
	
	return false;
}

bool IsVisibleOrigin(float pos_1[3], float pos_2[3], int entity)
{	
	float pos_start[3];
	pos_start = pos_1;
	
	pos_start[2] += 30.0;
	
	float pos_end[3];
	pos_end = pos_2;
	
	pos_end[2] += 30.0;
	
	TR_TraceRayFilter(pos_start, pos_end, MASK_VISIBLE, RayType_EndPoint, TraceFilter_VisibleSafeDoor, entity);
	if (TR_DidHit(null))
	{
		return false;
	}
	
	return true;
}

bool TraceFilter_VisibleSafeDoor(int entity, int contentsMask, int door)
{
	if (entity == door) 
	{
		return true;
	}
	
	return false;
}

void OnStartTouch_Escape(const char[] output, int trigger, int client, float delay)
{
	if (!IsValidClientTeam2Alive(client))
	{
		return;
	}
	
	char targetname[MAX_NAME_LENGTH]; 
	GetEntPropString(trigger, Prop_Data, "m_iName", targetname, sizeof(targetname));
	
	int countdown = GetConVarInt(gc_teleport_countdown_escape);
	if (countdown <= 0)
	{
		return;
	}
	
	UnhookSingleEntityOutput(trigger, output, OnStartTouch_Escape);
	
	float pos_entity[3];
	GetEntPropVector(trigger, Prop_Data, "m_vecOrigin", pos_entity);
	
	GetClientAbsOrigin(client, gv_pos_teleport);
	gv_pos_teleport[2] += 10.0;
	
	float ang[3];
	
	ang[0] = 0.0;
	ang[1] = GetAngleOrigin(gv_pos_teleport, pos_entity);
	ang[2] = 0.0;
	
	MovePos_Forward(gv_pos_teleport, ang, 50.0);
	
	RTimerKill(gt_OnTrigger);
	
	DataPack pack;
	
	gt_OnTrigger = RTimerDataCreate(2.0, OnTrigger, pack, TIMER_REPEAT | TIMER_FLAG_ROUND_ONLY);
	
	WritePackCell(pack, EntIndexToEntRef(trigger));
	WritePackCell(pack, countdown);
}

void OnEntireTeamStartTouch_Escape(const char[] output, int trigger, int client, float delay)
{
	if (GetConVarInt(gc_teleport_countdown_escape_mode) >= 2)
	{
		if (RTimerKill(gt_EscapeVehicle_Countdown))
		{
			PrintHintTextToAll(" ");
		}
		
		for (int i = 1; i <= MAX_SURVIVORID; i++)
		{
			RTimerKill(gt_Force_PlayerSuicide[i]);
		}
	}
}

void OnEnable_Escape(const char[] output, int entity, int activator, float delay)
{
	if (GetConVarInt(gc_teleport_countdown_escape_mode) >= 2)
	{
		int trigger = GetEntPropEnt(entity, Prop_Data, "m_hOwnerEntity");
		
		char targetname[MAX_NAME_LENGTH]; 
		GetEntPropString(trigger, Prop_Data, "m_iName", targetname, sizeof(targetname));
		
		KvRewind(gk_escape_enabler);
		
		if (KvJumpToKey(gk_escape_enabler, targetname, false))
		{
			float time = KvGetFloat(gk_escape_enabler, "delay");
			
			KvRewind(gk_escape_enabler);
			
			gi_countdown_escape_vehile = GetConVarInt(gc_teleport_countdown_escape_vehile);
		
			gt_EscapeVehicle_Countdown = RTimerCreate(time, EscapeVehicle_Countdown, trigger, TIMER_REPEAT | TIMER_FLAG_ROUND_ONLY);
		}
	}
}

Action EscapeVehicle_Countdown(Handle timer, int owner)
{
	RTimerSetInterval(timer, 1.0);
	
	if (gi_countdown_escape_vehile > 0)
	{
		PrintHintTextToAll("%t: %d", "Vehicle Countdown", gi_countdown_escape_vehile);
		
		gi_countdown_escape_vehile --;
		return Plugin_Continue;
	}
	
	PrintHintTextToAll(" ");
	
	bool win;
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClientTeam2Alive(i))
		{
			if (!IsClientInTrigger(i, owner))
			{
				int survivorid = GetClientSurvivorId(i);
				if (survivorid)
				{
					RTimerKill(gt_Force_PlayerSuicide[survivorid]);
					
					gt_Force_PlayerSuicide[survivorid] = RTimerCreate(5.0, Force_PlayerSuicide, survivorid, TIMER_FLAG_ROUND_ONLY);
				}
			}
			else if (!IsFakeClient(i))
			{
				win = true;
			}
		}
	}
	
	if (!win)
	{
		if (GetConVarInt(gc_teleport_countdown_escape_mode) == 2)
		{
			for (int i = 1; i <= MAX_SURVIVORID; i++)
			{
				if (!RTimerIsValid(gt_Force_PlayerSuicide[i]))
				{
					gt_Force_PlayerSuicide[i] = RTimerCreate(5.0, Force_PlayerSuicide, i, TIMER_FLAG_ROUND_ONLY);
				}
			}
		}
		
		int i = -1;
		while ((i = FindEntityByClassname(i, "trigger_finale")) != -1)
		{
			DispatchKeyValue(i, "targetname", "disabled");
			InputEntity(i, "Disable");
		}
	}
	
	Handle plugin;
	Handle iterator = GetPluginIterator();
	
	char author	[MAX_NAME_LENGTH];
	char name	[MAX_NAME_LENGTH];
	char version[MAX_NAME_LENGTH];
	
	while (MorePlugins(iterator))
	{
		plugin = ReadPlugin(iterator);
		
		GetPluginInfo(plugin, PlInfo_Author, author, sizeof(author));
		if (StrContains(author, "skv", false) > -1)
		{
			GetPluginInfo(plugin, PlInfo_Name, name, sizeof(name));
			GetPluginInfo(plugin, PlInfo_Version, version, sizeof(version));
		
			if (StrContains(name, "Driver Mission", false) > -1 && StringToFloat(version) >= 5.5)
			{
				UnhookSingleEntityOutput(owner, "OnEntireTeamStartTouch", OnEntireTeamStartTouch_Escape);
				
				FireEntityOutput(owner, "OnEntireTeamStartTouch", owner, 0.0);
				
				delete plugin;
				delete iterator;
				
				return Plugin_Stop;
			}
		}
		
		delete plugin;
	}
	
	delete iterator;
	
	if (IsEntityValid(owner))
	{
		char targetname[MAX_NAME_LENGTH]; 
		GetEntPropString(owner, Prop_Data, "m_iName", targetname, sizeof(targetname));
	
		KvRewind(gk_escape_enabler);
		
		if (KvJumpToKey(gk_escape_enabler, targetname, false))
		{
			int entity = CreateEntityByName("logic_relay");
			if (IsEntityValid(entity))
			{
				DispatchKeyValue(entity, "spawnflags", "1"); // 2
				DispatchKeyValue(entity, "StartDisabled", "0");
				
				char num	[16];
				char value	[PLATFORM_MAX_PATH];
				
				int total = KvGetNum(gk_escape_enabler, "total", 0);
				
				if (total)
				{
					for (int i = 1; i <= total; i++)
					{
						FormatEx(num, sizeof(num), "%d", i);
						
						KvGetString(gk_escape_enabler, num, value, sizeof(value), "empty");
						if (!strcmp(value, "empty"))
						{
							break;
						}
						else
						{
							DispatchKeyValue(entity, "OnTrigger", value);
						}
					}
					
					DispatchSpawn(entity);
					AcceptEntityInput(entity, "Trigger");
				}
				
				AcceptEntityInput(entity, "Kill");
			}
		}
	}
	
	return Plugin_Stop;
}

void Force_PlayerSuicide(Handle timer, int survivorid)
{
	if (gb_finale_win)
	{
		return;
	}
	
	int client = GetClientOfSurvivorId(survivorid);
	if (IsValidClientTeam2Alive(client))
	{
		ForcePlayerSuicide(client);
	}
}

int SafeRoomTrigger_Spawn(int safedoor)
{
	int info_changelevel = FindEntityByClassname(-1, "info_changelevel");
	if (!IsEntityValid(info_changelevel))
	{
		return 0;
	}
	
	char targetname[MAX_NAME_LENGTH];
	
	int i = -1;
	while ((i = FindEntityByClassname(i, "trigger_multiple")) != -1)
	{
		GetEntPropString(i, Prop_Data, "m_iName", targetname, sizeof(targetname));
		if (!strcmp(targetname, TRIGGER_SAFEROOM_NAME))
		{
			InputKill(i);
		}
	}
	
	float vMins[3];
	GetEntPropVector(info_changelevel, Prop_Data, "m_vecMins", vMins);
	
	float vMaxs[3];
	GetEntPropVector(info_changelevel, Prop_Data, "m_vecMaxs", vMaxs);
	
	float pos_spawn[3];
	GetEntPropVector(info_changelevel, Prop_Data, "m_vecMaxs", pos_spawn);
	
	vMaxs[0] = (vMaxs[0] - vMins[0]) * 0.5;
	vMaxs[1] = (vMaxs[1] - vMins[1]) * 0.5;
	vMaxs[2] = (vMaxs[2] - vMins[2]) * 0.5;
	
	vMins[0] = vMaxs[0] * (-1.0);
	vMins[1] = vMaxs[1] * (-1.0);
	vMins[2] = vMaxs[2] * (-1.0);
	
	pos_spawn[0] -= vMaxs[0];
	pos_spawn[1] -= vMaxs[1];
	pos_spawn[2] -= vMaxs[2];
	
	float scale = 1.05;
	
	vMins[0] *= scale;
	vMins[1] *= scale;
	vMins[2] *= 1.10;
	
	vMaxs[0] *= scale;
	vMaxs[1] *= scale;
	
	int entity = CreateEntityByName("trigger_multiple");
	if (entity == -1)
	{
		return 0;
	}
	
	if (IsEntityValid(safedoor))
	{
		SetEntPropEnt(entity, Prop_Data, "m_hOwnerEntity", safedoor);
	}
	else
	{
		HookSingleEntityOutput(entity, "OnStartTouch", OnStartTouch_SafeRoom);
	}
	
	DispatchKeyValue(entity, "targetname", TRIGGER_SAFEROOM_NAME);
	DispatchKeyValue(entity, "spawnflags", "1");
	DispatchKeyValue(entity, "entireteam", "2");
	DispatchKeyValue(entity, "allowincap", "1");
	DispatchKeyValue(entity, "wait", "1.0");
	
	DispatchSpawn(entity);
	ActivateEntity(entity);
	
	//pos_spawn[2] += 2.0;
	TeleportEntity(entity, pos_spawn);
	
	SetEntityModel(entity, gs_model_trigger);
	
	SetEntPropVector(entity, Prop_Send, "m_vecMins", vMins);
	SetEntPropVector(entity, Prop_Send, "m_vecMaxs", vMaxs);
	SetEntProp(entity, Prop_Send, "m_nSolidType", 2);
	
	int enteffects = GetEntProp(entity, Prop_Send, "m_fEffects");
	enteffects |= 32;
	SetEntProp(entity, Prop_Send, "m_fEffects", enteffects); 
	
	return entity;
}

void DoorwayTrigger_Spawn(int safedoor)
{
	if (!IsEntityValid(safedoor))
	{
		return;
	}
	
	float pos_spawn[3];
	GetEntPropVector(safedoor, Prop_Data, "m_vecAbsOrigin", pos_spawn);
	
	float vMins[3];
	GetEntPropVector(safedoor, Prop_Data, "m_vecMins", vMins);
	
	vMins[1] = -27.0;
	vMins[0] = -27.0;
		
	float vMaxs[3];
	GetEntPropVector(safedoor, Prop_Data, "m_vecMaxs", vMaxs);
	
	vMaxs[1] = 27.0;
	vMaxs[0] = 27.0;
		
	int entity = CreateEntityByName("trigger_multiple");
	if (entity == -1)
	{
		return;
	}
	
	SetEntPropEnt(entity, Prop_Data, "m_hOwnerEntity", safedoor);
			
	DispatchKeyValue(entity, "targetname", TRIGGER_DOORWAY_NAME);
	DispatchKeyValue(entity, "spawnflags", "1");
	DispatchKeyValue(entity, "allowincap", "0");
	DispatchKeyValue(entity, "entireteam", "2");
	DispatchKeyValue(entity, "wait", "0.1");
		
	DispatchSpawn(entity);
	ActivateEntity(entity);
	
	TeleportEntity(entity, pos_spawn);
	
	SetEntityModel(entity, gs_model_trigger);
	
	SetEntPropVector(entity, Prop_Send, "m_vecMins", vMins);
	SetEntPropVector(entity, Prop_Send, "m_vecMaxs", vMaxs);
	SetEntProp(entity, Prop_Send, "m_nSolidType", 2);
	
	int enteffects = GetEntProp(entity, Prop_Send, "m_fEffects");
	enteffects |= 32;
	SetEntProp(entity, Prop_Send, "m_fEffects", enteffects); 
	
	HookSingleEntityOutput(entity, "OnStartTouch", OnStartTouch_doorway);
	HookSingleEntityOutput(entity, "OnTrigger", OnStartTouch_doorway);
}

void OnStartTouch_doorway(const char[] output, int trigger, int client, float delay)
{
	if (!IsVisible(client, GetEntPropEnt(trigger, Prop_Data, "m_hOwnerEntity")))
	{
		return;
	}
	
	UnhookSingleEntityOutput(trigger, "OnStartTouch", OnStartTouch_doorway);
	UnhookSingleEntityOutput(trigger, "OnTrigger", OnStartTouch_doorway);
	
	GetClientAbsOrigin(client, gv_pos_opener);
	
	InputKill(trigger);
}

bool IsVisible(int client, int entity)
{
	if (!IsValidClientTeleport(client))
	{
		return false;
	}
	
	if (!IsEntityValid(entity))
	{
		return false;
	}
		
	float pos_start[3];
	GetClientEyePosition(client, pos_start);
	
	float pos_end[3];
	GetEntPropVector(entity, Prop_Data, "m_vecOrigin", pos_end);
	
	char classname[MAX_NAME_LENGTH];
	GetEntityClassname(entity, classname, sizeof(classname));
	
	/*float ang_client[3];
	GetClientEyeAngles(client, ang_client);
	
	ang_client[0] = 0.0;
	ang_client[2] = 0.0;
	
	MovePos_Forward(pos_start, ang_client, 5.0); // 10.0
	*/
	TR_TraceRayFilter(pos_start, pos_end, MASK_SOLID, RayType_EndPoint, TraceFilter_Visible);
	if (TR_DidHit(null))
	{
		int index = TR_GetEntityIndex(null);
				
		if (index == entity)
		{
			return true;
		}
		
		return false;
	}
	
	return true;
}

bool TraceFilter_Visible(int entity, int contentsMask)
{
	char classname[MAX_NAME_LENGTH];
	GetEntityClassname(entity, classname, sizeof(classname));
	
	if (!strcmp(classname, "prop_door_rotating_checkpoint"))
	{
		return true;
	}
		
	if (entity > 0 && IsEntityValid(entity)) return false;
	
	return true;
}

Action OnTrigger(Handle timer, DataPack pack)
{
	RTimerSetInterval(timer, 1.0);
	
	ResetPack(pack);
	
	int trigger 	= EntRefToEntIndex(ReadPackCell(pack));
	int countdown 	= ReadPackCell(pack);
	
	if (!IsSurvivorsGathered(trigger))
	{
		Teleport_Cancel();
		
		return Plugin_Continue;
	}
	
	if (!GetConVarBool(gc_teleport_bot_countdown) && IsAllHumansInside(trigger))
	{
		RTimerKill(gt_Teleport);
		Teleport(null, EntIndexToEntRef(trigger));
		
		return Plugin_Stop;
	}
	
	if (OnEntireTeam(trigger))
	{
		Teleport_Cancel();
		return Plugin_Continue;
	}
	
	if (RTimerIsValid(gt_Teleport))
	{
		return Plugin_Continue;
	}
	
	gi_teleport_countdown = countdown + 1;
	
	gt_Teleport = RTimerCreate(1.0, Teleport, EntIndexToEntRef(trigger), TIMER_REPEAT | TIMER_FLAG_ROUND_ONLY);
	
	return Plugin_Continue;
}

bool OnEntireTeam(int trigger)
{
	if (!IsEntityValid(trigger))
	{
		return false;
	}
	
	int people;
	int people_inside;
			
	for (int client = 1; client <= MaxClients; client ++)
	{
		if (IsValidClientTeam2Alive(client))
		{
			people ++;
				
			if (IsClientInTrigger(client, trigger))
			{
				people_inside ++;
			}
		}
	}
	
	if (people == people_inside)
	{
		return true;
	}
	
	return false;
}

int IsSurvivorsGathered(int trigger)
{
	if (!IsEntityValid(trigger))
	{
		return 0;
	}
	
	bool bot = GetConVarBool(gc_teleport_percent_bot);
	
	int people;
	int people_inside;
	
	int admin;
	int admin_flags;
	int admin_inside;
	int admin_outside;
	
	for (int client = 1; client <= MaxClients; client ++)
	{
		if (IsValidClientTeleport(client))
		{
			admin_flags = GetUserFlagBits(client);
			if (admin_flags)
			{
				admin ++;
			}
			
			if (bot && IsFakeClient(client) || !IsFakeClient(client))
			{
				people ++;
				
				if (IsClientInTrigger(client, trigger))
				{
					people_inside ++;
					
					if (admin_flags)
					{
						admin_inside ++;
					}
				}
				else
				{
					if (admin_flags)
					{
						admin_outside = client;
					}
				}
			}
		}
	}
	
	gi_gather_percent = 0;
	
	if (!people)
	{
		return 0;
	}
	
	int percent = RoundFloat(float(people_inside) / float(people) * 100.0);
	
	if (admin)
	{
		if (GetConVarBool(gc_teleport_admin_inside) && admin_inside)
		{
			percent = 100;
		}
		
		if (GetConVarBool(gc_teleport_admin_wait) && admin_outside)
		{
			percent = 1;
		}
		else
		{
			admin_outside = 0;
		}
	}
	
	gi_gather_percent 	= percent;
		
	if (percent < GetConVarInt(gc_teleport_percent))
	{
		IsSurvivorsEntireTeam(trigger, people, admin_outside);
		return 0;
	}
	
	return percent;
}

bool IsSurvivorsEntireTeam(int trigger, int people, int admin_index)
{
	int teleport_percent = GetConVarInt(gc_teleport_percent);
	if (gi_gather_percent >= teleport_percent)
	{
		return true;
	}
	
	int gathered_survivors 	= RoundFloat(float(gi_gather_percent) * 0.01 * float(people));
	
	float min_convar_survivors 	= float(teleport_percent) * 0.01 * float(people);
	
	int min_survivors = RoundFloat(min_convar_survivors);
	if (min_convar_survivors > min_survivors)
	{
		min_survivors ++; 
	}
	
	if (gathered_survivors < min_survivors && gi_gather_percent)
	{
		char name[MAX_NAME_LENGTH];
		
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsValidClientTeam2Alive(i) && IsClientInTrigger(i, trigger))
			{
				if (!admin_index)
				{
					PrintHintText(i, "%t", "Not enough survivors", min_survivors);
				}
				else
				{
					FormatEx(name, sizeof(name), "%N", admin_index);
					PrintHintText(i, "%t", "Admin wait", name);
				}
			}
		}
		
		return false;
	}
	
	return true;
}


public void OnMissionLost()
{
	gb_mission_lost = true;
}

void Event_finale_vehicle_ready(Handle event, const char[] name, bool dontBroadcast)
{
	gb_vehicle_ready = true;
}

void Event_finale_win(Handle event, const char[] name, bool dontBroadcast)
{
	gb_finale_win = true;
	
	RTimerKill(gt_EscapeVehicle_Countdown);
	
	Delete_Timers();
}

public void OnMapEnd()
{
	Delete_Timers();
	Delete_Files();
}

public void OnMapTransit()
{
	Delete_Timers();
}

public void OnMapRestart()
{
	Delete_Timers();
}

public void OnMissionChange()
{
	Delete_Timers();
}

public void OnServerEmpty()
{
	Delete_Timers();
	Delete_Files();
		
	char plugin_name[PLATFORM_MAX_PATH];
	GetPluginFilename(INVALID_HANDLE, plugin_name, sizeof(plugin_name));
	
	ServerCommand("sm plugins reload \"%s\"", plugin_name);
}

void Delete_Files()
{
	if (FileExists(FILE_BUTTON_TRIGGER))
	{
		DeleteFile(FILE_BUTTON_TRIGGER);
	}
	
	if (FileExists(FILE_ESCAPE_ENABLER))
	{
		DeleteFile(FILE_ESCAPE_ENABLER);
	}
}

void Delete_Timers()
{
	for (int i = 1; i <= MAX_SURVIVORID; i++)
	{
		gi_help_owner	[i] = 0;
		gi_help_target	[i] = 0;
	}
	
	float vec[3];
	gv_pos_opener 	= vec;
	gv_pos_teleport = vec;
	
	RTimerKill(gt_Teleport);
}

void Search_ButtonTriggers(int button)
{
	if (gk_button_triggers == null)
	{
		gk_button_triggers = CreateKeyValues("button_triggers");
		if (gk_button_triggers == null)
		{
			return;
		}
		
		if (!FileToKeyValues(gk_button_triggers, FILE_BUTTON_TRIGGER))
		{
			return;
		}
	}
	
	KvRewind(gk_button_triggers);
	
	if (!IsEntityValid(button))
	{
		return;
	}
	
	char targetname_button[MAX_NAME_LENGTH]; 
	GetEntPropString(button, Prop_Data, "m_iName", targetname_button, sizeof(targetname_button));
	
	if (!strlen(targetname_button))
	{
		return;
	}
	
	if (!KvJumpToKey(gk_button_triggers, targetname_button, false))
	{
		return;
	}
	
	char key_value	[PLATFORM_MAX_PATH];
	KvGetString(gk_button_triggers, "hammerid", key_value, sizeof(key_value));
	
	int hammerid = StringToInt(key_value);
	if (!hammerid)
	{
		KvRewind(gk_button_triggers);
		return;
	}
	
	int entity = FindEntityByHammerid(hammerid);
	if (entity == -1)
	{
		KvRewind(gk_button_triggers);
		return;
	}
	
	SetEntPropEnt(entity, Prop_Data, "m_hOwnerEntity", button);
	
	HookSingleEntityOutput(button, "OnUseLocked", OnUseLocked);
	HookSingleEntityOutput(button, "OnPressed", OnPressed);
	
	KvRewind(gk_button_triggers);
}

void Search_EscapeTriggers(int trigger)
{
	if (gk_escape_enabler == null)
	{
		gk_escape_enabler = CreateKeyValues("escape_enabler");
		if (gk_escape_enabler == null)
		{
			return;
		}
		
		if (!FileToKeyValues(gk_escape_enabler, FILE_ESCAPE_ENABLER))
		{
			return;
		}
	}
	
	KvRewind(gk_escape_enabler);
	
	if (!IsEntityValid(trigger))
	{
		return;
	}
	
	char targetname[MAX_NAME_LENGTH]; 
	GetEntPropString(trigger, Prop_Data, "m_iName", targetname, sizeof(targetname));
	
	if (!strlen(targetname))
	{
		return;
	}
		
	if (!KvJumpToKey(gk_escape_enabler, targetname, false))
	{
		return;
	}
	
	char key_value	[PLATFORM_MAX_PATH];
	KvGetString(gk_escape_enabler, "hammerid", key_value, sizeof(key_value));
	
	int hammerid = StringToInt(key_value);
	if (!hammerid)
	{
		KvRewind(gk_escape_enabler);
		return;
	}
	
	int entity = FindEntityByHammerid(hammerid);
	if (entity == -1)
	{
		KvRewind(gk_escape_enabler);
		return;
	}
	
	char output	[PLATFORM_MAX_PATH];
	KvGetString(gk_escape_enabler, "output", output, sizeof(output));
	
	SetEntPropEnt(entity, Prop_Data, "m_hOwnerEntity", trigger);
	HookSingleEntityOutput(entity, output, OnEnable_Escape);
		
	KvRewind(gk_escape_enabler);
}

int FindEntityByHammerid(int hammerid)
{
	for (int i = MaxClients; i <= MAX_ENTITIES; i++)
	{
		if (IsEntityValid(i))
		{
			if (GetEntProp(i, Prop_Data, "m_iHammerID") == hammerid)
			{
				return i;
			}
		}
	}
	
	return -1;
}

// pos_1 смотрит на pos_2
float GetAngleOrigin(float pos_1[3], float pos_2[3])
{
	float prepare1 = pos_1[1] - pos_2[1];
	float prepare2 = pos_1[0] - pos_2[0];
		
	float angle = ArcTangent(prepare1 / prepare2) / 0.0174533;
	
	if (pos_2[0] < pos_1[0])
	{
		if (angle < 0.0)
		{
			angle += 180.0;
		}
		else
		{
			angle -= 180.0;
		}
	}
	
	return angle;
}

int GetTriggerOfButton(int entity)
{
	if (!IsEntityValid(entity))
	{
		return 0;
	}
	
	int i = -1;
	while ((i = FindEntityByClassname(i, "trigger_multiple")) != -1)
	{
		if (GetEntPropEnt(i, Prop_Data, "m_hOwnerEntity") == entity)
		{
			return i;
		}
	}
	
	return 0;
}

Action Teleport(Handle timer, int ref)
{
	if (gb_mission_lost)
	{
		return Plugin_Stop;
	}
	
	if (timer != null)
	{
		gi_teleport_countdown --;
		if (gi_teleport_countdown > 0)
		{
			PrintHintTextToAll("%t: %d", "Countdown", gi_teleport_countdown);
			return Plugin_Continue;
		}
	}
		
	RTimerKill(gt_OnTrigger);
	
	int trigger = EntRefToEntIndex(ref);
	if (!IsEntityValid(trigger))
	{
		return Plugin_Stop;
	}
	
	char classname[MAX_NAME_LENGTH];
	GetEntityClassname(trigger, classname, sizeof(classname));
	
	if (strcmp(classname, "trigger_finale"))
	{
		char name[MAX_NAME_LENGTH];
		
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsValidClientTeam3Alive(i) && IsClientInTrigger(i, trigger) && IsAnySurvivorNear_Watch(i, 400.0))
			{
				GetClientName(i, name, sizeof(name));
				
				gi_teleport_countdown = 0;
				PrintHintTextToAll("%t", "Infected", name);
				
				if (timer == null)
				{
					gt_Teleport = RTimerCreate(1.0, Teleport, ref, TIMER_REPEAT | TIMER_FLAG_ROUND_ONLY);
				}
				
				return Plugin_Continue;
			}
		}
	}
	
	char targetname[MAX_NAME_LENGTH];
	GetEntPropString(trigger, Prop_Data, "m_iName", targetname, sizeof(targetname));
	
	if (!strcmp(targetname, TRIGGER_SAFEROOM_NAME))
	{
		int safedoor = GetEntPropEnt(trigger, Prop_Data, "m_hOwnerEntity");
		if (IsEntityValid(safedoor))
		{
			if (GetEntProp(safedoor, Prop_Data, "m_spawnflags") == 32768)
			{
				gi_teleport_countdown = 0;
				PrintHintTextToAll("%t", "Safedoor");
				
				if (timer == null)
				{
					gt_Teleport = RTimerCreate(1.0, Teleport, ref, TIMER_REPEAT | TIMER_FLAG_ROUND_ONLY);
				}
				
				return Plugin_Continue;
			}
				
			InputEntity(safedoor, "Close"); // , _, 0.5
		}
		else
		{
			UnhookSingleEntityOutput(trigger, "OnStartTouch", OnStartTouch_SafeRoom);
		}
		
		if (!gv_pos_teleport[0] && !gv_pos_teleport[1] && !gv_pos_teleport[2])
		{
			return Plugin_Stop;
		}
	}
	else
	{
		int button = GetEntPropEnt(trigger, Prop_Data, "m_hOwnerEntity");
		if (IsEntityValid(button))
		{
			GetEntityClassname(button, classname, sizeof(classname));
		
			if (!strcmp(classname, "func_button"))
			{
				UnhookSingleEntityOutput(button, "OnPressed", OnPressed);
				
				InputEntity(button, "Unlock");
				InputEntity(button, "Press"); // , _, 0.5
			}
		}
	}
	
	PrintHintTextToAll("%t", "Teleport");
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsValidClientTeleport(i))
		{
			if (IsValidClientTeam2Alive(i))
			{
				ForcePlayerSuicide(i);
			}
		}
		else
		{
			TeleportClient(i, gv_pos_teleport);
		}
	}
	
	return Plugin_Stop;
}

int IsAnySurvivorNear_Watch(int client, float distance)
{
	float pos_client[3];
	GetClientEyePosition(client, pos_client);
	
	float pos_survivor[3];
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClientTeam2Alive(i))
		{
			GetClientEyePosition(i, pos_survivor);
			
			if (GetVectorDistance(pos_client, pos_survivor) <= distance)
			{
				if (IsVisibleClient(i, client))
				{
					return i;
				}
			}
		}
	}
	
	return 0;
}

bool IsVisibleClient(int survivor, int client)
{
	float pos_start[3];
	GetClientEyePosition(survivor, pos_start);
	
	float pos_end[3];
	GetClientEyePosition(client, pos_end);
	
	float ang_client[3];
	GetClientEyeAngles(survivor, ang_client);
	
	ang_client[0] = 0.0;
	ang_client[2] = 0.0;
	
	MovePos_Forward(pos_end, ang_client, 10.0);
	
	TR_TraceRayFilter(pos_start, pos_end, MASK_VISIBLE, RayType_EndPoint, TraceFilter_VisibleClient);
	if (TR_DidHit(null))
	{
		int index = TR_GetEntityIndex(null);
		
		if (index == client)
		{
			return true;
		}
		
		return false;
	}
	
	return true;
}

bool TraceFilter_VisibleClient(int entity, int contentsMask)
{
	if (IsValidClient(entity)) return false;
	
	return true;
}

void Teleport_Cancel()
{
	if (RTimerIsValid(gt_Teleport))
	{
		PrintHintTextToAll("%t", "Teleport Canceled");
		RTimerKill(gt_Teleport);
	}
}

bool IsValidClientTeleport(int client)
{
	if (!IsValidClientTeam2Alive(client))
	{
		return false;
	}
	
	if (IsSurvivorHanging(client) ||
		IsSurvivorIncapacitated(client) ||
		IsSurvivorPounced(client) ||
		IsSurvivorGrabbed(client) ||
		IsSurvivorPummel(client) ||
		IsSurvivorCarry(client) ||
		IsSurvivorJockey(client))
	{
		return false;
	}
	
	return true;
}

void Search_Trigger()
{
	Delete_Files();
	
	if (gk_button_triggers != null)
	{
		delete gk_button_triggers;
	}
	
	gk_button_triggers = CreateKeyValues("button_triggers");
	
	if (gk_escape_enabler != null)
	{
		delete gk_escape_enabler;
	}
	
	gk_escape_enabler = CreateKeyValues("escape_enabler");
	
	EscapeTriggers_Remove();
	
	char classname			[PLATFORM_MAX_PATH];
	char key				[PLATFORM_MAX_PATH];
	char keyvalue			[PLATFORM_MAX_PATH];
	char button_targetname	[PLATFORM_MAX_PATH];
	char trigger_targetname	[PLATFORM_MAX_PATH];
	char trigger_output		[PLATFORM_MAX_PATH];
		
	int hammerid; int start_disabled; int unlock;
	
	EntityLumpEntry entry;
	
	int d;
	char num	[16];
	
	bool search_button_trigger;
	bool search_escape_enabler;
	
	for (int i, n = EntityLump.Length(); i < n; i++)
	{
		entry = EntityLump.Get(i);
		
		if (entry.GetNextKey("classname", classname, sizeof(classname)) != -1)
		{
			if (!strcmp(classname, "trigger_multiple"))
			{
				entry.GetNextKey("targetname", trigger_targetname, sizeof(trigger_targetname));
					
				hammerid = 0;
					
				if (entry.GetNextKey("hammerid", keyvalue, sizeof(keyvalue)) != -1)
				{
					hammerid = StringToInt(keyvalue);
				}
				
				if (entry.GetNextKey("OnEntireTeamStartTouch", keyvalue, sizeof(keyvalue)) != -1)
				{
					unlock = 0; start_disabled = 0;
											
					for (int j = 0; j < entry.Length; j++)
					{
						entry.Get(j, key, sizeof(key), keyvalue, sizeof(keyvalue));
						
						if (!strcmp(key, "StartDisabled"))
						{
							start_disabled = StringToInt(keyvalue);
						}
						else if (!strcmp(key, "OnEntireTeamStartTouch") &&
								StrContains(keyvalue, "UnLock", false) > -1)
						{
							unlock = 1;
							FormatEx(trigger_output, sizeof(trigger_output), keyvalue);
						}
					}
					
					if (unlock)
					{
						if (GetEngineVersion() == Engine_Left4Dead)
						{
							SplitString(trigger_output, ",", button_targetname, sizeof(button_targetname));
						}
						else
						{
							SplitString(trigger_output, "", button_targetname, sizeof(button_targetname));
						}
						
						search_button_trigger = Search_ButtonTrigger(hammerid, button_targetname);
					}
					else if (strlen(trigger_targetname)) 
					{
						if (start_disabled == 1 || 
							StrContains(trigger_targetname, "escape", false) > -1 ||
							!strcmp(trigger_targetname, "trigger_heli") ||
							!strcmp(trigger_targetname, "trigger_escape"))
						{
							EscapeTrigger_Set(hammerid);
							
							if (Search_EnablerTrigger(trigger_targetname))
							{
								KvRewind(gk_escape_enabler);
		
								if (KvJumpToKey(gk_escape_enabler, trigger_targetname, false))
								{
									search_escape_enabler = true;
									
									d = 0;
								
									for (int j = 0; j < entry.Length; j++)
									{
										entry.Get(j, key, sizeof(key), keyvalue, sizeof(keyvalue));
										
										if (!strcmp(key, "OnEntireTeamStartTouch"))
										{
											d ++;
											
											FormatEx(num, sizeof(num), "%d", d);
											KvSetString(gk_escape_enabler, num, keyvalue);
										}
									}
									
									KvSetNum(gk_escape_enabler, "total", d);
									KvRewind(gk_escape_enabler);
								}
							}
						}
					}
				}
			}
		}
						
		delete entry;
	}
	
	if (search_button_trigger)
	{
		KeyValuesToFile(gk_button_triggers, FILE_BUTTON_TRIGGER);
	}
	
	if (search_escape_enabler)
	{
		KeyValuesToFile(gk_escape_enabler, FILE_ESCAPE_ENABLER);
	}
}

bool Search_EnablerTrigger(char trigger_targetname[PLATFORM_MAX_PATH])
{
	char hammerid	[PLATFORM_MAX_PATH];
	char key		[PLATFORM_MAX_PATH];
	char keyvalue	[PLATFORM_MAX_PATH];
	char name		[PLATFORM_MAX_PATH];
	char temp		[PLATFORM_MAX_PATH];
	char buffer		[PLATFORM_MAX_PATH];
	char new_value	[PLATFORM_MAX_PATH];
	
	int len;
	
	EntityLumpEntry entry;
	
	for (int i, n = EntityLump.Length(); i < n; i++)
	{
		entry = EntityLump.Get(i);
		
		for (int j = 0; j < entry.Length; j++)
		{
			entry.Get(j, key, sizeof(key), keyvalue, sizeof(keyvalue));
			
			SplitString(keyvalue, ",", name, sizeof(name));
			
			if (strcmp(key, "targetname") && 
				!strcmp(name, trigger_targetname) &&
				StrContains(keyvalue, "Enable") > -1)
			{
				entry.GetNextKey("hammerid", hammerid, sizeof(hammerid));
							
				KvRewind(gk_escape_enabler);
		
				if (KvJumpToKey(gk_escape_enabler, trigger_targetname, true))
				{
					KvSetString(gk_escape_enabler, "hammerid", hammerid);
					KvSetString(gk_escape_enabler, "output", key);
					
					if (GetEngineVersion() == Engine_Left4Dead)
					{
						FormatEx(temp, sizeof(temp), keyvalue);
						FormatEx(new_value, sizeof(new_value), "%s,Enable,,", trigger_targetname);
						
						len = strlen(new_value);
						strcopy(temp, sizeof(temp), temp[len]);
						
						SplitString(temp, ",", buffer, sizeof(buffer));
						
						KvSetFloat(gk_escape_enabler, "delay", StringToFloat(buffer));
					}
					else
					{
						FormatEx(temp, sizeof(temp), keyvalue);
						FormatEx(new_value, sizeof(new_value), "%sEnable", trigger_targetname);
						
						len = strlen(new_value);
						strcopy(temp, sizeof(temp), temp[len]);
						
						SplitString(temp, "", buffer, sizeof(buffer));
						
						KvSetFloat(gk_escape_enabler, "delay", StringToFloat(buffer));
					}
					
					KvRewind(gk_escape_enabler);
				}
				
				delete entry;
				return true;
			}
		}
								
		delete entry;
	}
	
	return false;
}

bool Search_ButtonTrigger(int trigger_hammerid, char button_targetname[PLATFORM_MAX_PATH])
{
	char classname	[PLATFORM_MAX_PATH];
	char keyvalue	[PLATFORM_MAX_PATH];
	char targetname	[PLATFORM_MAX_PATH];
	
	EntityLumpEntry entry;
	
	for (int i, n = EntityLump.Length(); i < n; i++)
	{
		entry = EntityLump.Get(i);
		
		if (entry.GetNextKey("classname", classname, sizeof(classname)) != -1)
		{
			if (!strcmp(classname, "func_button"))
			{
				entry.GetNextKey("targetname", targetname, sizeof(targetname));
				if (!strcmp(button_targetname, targetname))
				{
					if (entry.GetNextKey("hammerid", keyvalue, sizeof(keyvalue)) != -1)
					{
						if (gk_button_triggers != null)
						{
							KvRewind(gk_button_triggers);
		
							if (KvJumpToKey(gk_button_triggers, targetname, true))
							{
								KvSetNum(gk_button_triggers, "hammerid", trigger_hammerid);
								
								KvRewind(gk_button_triggers);
							}
						}
						
						delete entry;
						return true;
					}
				}
			}
		}
						
		delete entry;
	}
	
	return false;
}

void EscapeTrigger_Set(int hammerid)
{
	if (EscapeTrigger_Is(hammerid))
	{
		return;
	}
	
	for (int i = 1; i <= MAX_ESCAPE_DATA; i++)
	{
		if (!gi_escape_trigger_hammerid[i])
		{
			gi_escape_trigger_hammerid[i] = hammerid;
			
			break;
		}
	}
}

bool EscapeTrigger_Is(int hammerid)
{
	for (int i = 1; i <= MAX_ESCAPE_DATA; i++)
	{
		if (gi_escape_trigger_hammerid[i] && gi_escape_trigger_hammerid[i] == hammerid)
		{
			return true;
		}
	}
	
	return false;
}

void EscapeTriggers_Remove()
{
	for (int i = 1; i <= MAX_ESCAPE_DATA; i++)
	{
		gi_escape_trigger_hammerid[i] = 0;
	}
}

void Search_SafeDoor()
{
	float vec[3];
	gv_pos_teleport = vec;
			
	int safedoor = -1;
		
	int i = -1;
	while ((i = FindEntityByClassname(i, "prop_door_rotating_checkpoint")) != -1)
	{
		if (GetEntProp(i, Prop_Data, "m_spawnflags") & 8192)
		{
			if (!IsAnySurvivorNearEntity(i, 500.0))
			{
				safedoor = i;
				
				HookSingleEntityOutput(safedoor, "OnFullyClosed", OnFullyClosed);
				
				DoorwayTrigger_Spawn(safedoor);
							
				break;
			}
		}
	}
	
	SafeRoomTrigger_Spawn(safedoor);
}

int IsAnySurvivorNearEntity(int entity, float distance)
{
	float pos_entity[3];
	GetEntPropVector(entity, Prop_Send, "m_vecOrigin", pos_entity);
	
	float pos_survivor[3];
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClientTeam2Alive(i))
		{
			GetClientEyePosition(i, pos_survivor);
				
			if (GetVectorDistance(pos_entity, pos_survivor) <= distance)
			{
				return i;
			}
		}
	}
	
	return 0;
}

bool IsClientInTrigger(int client, int trigger)
{
	if (!IsEntityValid(trigger))
	{
		return false;
	}
	
	float vOrigin[3];
	GetClientAbsOrigin(client, vOrigin);
	
	float pos_spawn[3];
	GetEntityOrigin(trigger, pos_spawn);
	
	float vMins[3];
	GetEntPropVector(trigger, Prop_Send, "m_vecMins", vMins);
	
	float scale = 1.20;
	
	vMins[0] *= scale;
	vMins[1] *= scale;
	vMins[2] *= scale;
	
	vMins[0] += pos_spawn[0];
	vMins[1] += pos_spawn[1];
	vMins[2] += pos_spawn[2];
	
	float vMaxs[3];
	GetEntPropVector(trigger, Prop_Send, "m_vecMaxs", vMaxs);
	
	vMaxs[0] *= scale;
	vMaxs[1] *= scale;
	vMaxs[2] *= scale;
	
	vMaxs[0] += pos_spawn[0];
	vMaxs[1] += pos_spawn[1];
	vMaxs[2] += pos_spawn[2];
	
	if (vOrigin[0] >= vMins[0] &&
		vOrigin[0] <= vMaxs[0] &&
		vOrigin[1] >= vMins[1] &&
		vOrigin[1] <= vMaxs[1] &&
		vOrigin[2] >= vMins[2] &&
		vOrigin[2] <= vMaxs[2])
	{
		return true;
	}
	
	GetClientEyePosition(client, vOrigin);
	
	if (vOrigin[0] >= vMins[0] &&
		vOrigin[0] <= vMaxs[0] &&
		vOrigin[1] >= vMins[1] &&
		vOrigin[1] <= vMaxs[1] &&
		vOrigin[2] >= vMins[2] &&
		vOrigin[2] <= vMaxs[2])
	{
		return true;
	}
	
	return false;
}

void GetEntityOrigin(int entity, float vec[3])
{
	if (HasEntProp(entity, Prop_Data, "m_vecAbsOrigin"))
	{
		GetEntPropVector(entity, Prop_Data, "m_vecAbsOrigin", vec);
	}
	else
	{
		int parent = GetEntPropEnt(entity, Prop_Data, "m_pParent");
		if (IsEntityValid(parent))
		{
			GetEntPropVector(parent, Prop_Data, "m_vecOrigin", vec);
		}
		else
		{
			GetEntPropVector(entity, Prop_Data, "m_vecOrigin", vec);
		}
	}
}

Action SearchFarBots(Handle timer)
{
	if (gb_vehicle_ready)
	{
		return Plugin_Stop;
	}
	
	if (RTimerIsValid(gt_Teleport))
	{
		return Plugin_Continue;
	}
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsAnySurvivorNearBot(i))
		{
			if (!IsValidClientTeleport(i))
			{
				if (IsValidClientTeam2Alive(i) && IsFakeClient(i) && !IsSurvivorReviveOwner(i))
				{
					ForcePlayerSuicide(i);
				}
			}
			else
			{
				if (!IsSurvivorReviveTarget(i))
				{
					TeleportSurvivorBot(i);
				}
			}
		}
	}
	
	return Plugin_Continue;
}

void TeleportSurvivorBot(int bot)
{
	if (!IsValidClientTeam2Alive(bot) || !IsFakeClient(bot))
	{
		return;
	}
	
	int client = GetNearSurvivor(bot);
	if (!client)
	{
		return;
	}
	
	float pos_client[3];
	GetTeleportOrigin(client, pos_client);
	
	TeleportClient(bot, pos_client);
}

void GetTeleportOrigin(int client, float vec[3])
{
	if (IsSurvivorHanging(client))
	{
		float ang_client[3];
		GetClientAbsAngles(client, ang_client);
			
		GetClientEyePosition(client, vec);
		vec[2] += 5.0;
			
		MovePos_Forward(vec, ang_client, 20.0);
	}
	else
	{
		GetClientAbsOrigin(client, vec);
		vec[2] += 2.5;
	}
}

int GetNearSurvivor(int client)
{
	if (!IsValidClientTeam2Alive(client))
	{
		return 0;
	}
	
	float pos_client[3];
	GetClientEyePosition(client, pos_client);
	
	float pos_i[3];
	float near_distance; float distance_i_client;	
	
	int near_survivor;
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClientTeam2Alive(i) && !IsFakeClient(i))
		{
			GetClientEyePosition(i, pos_i);
			
			distance_i_client = GetVectorDistance(pos_i, pos_client);
			if (!near_distance ||  near_distance > distance_i_client)
			{
				near_distance = distance_i_client;
				near_survivor = i;
			}
		}
	}
	
	return near_survivor;
}

bool IsAnySurvivorNearBot(int bot)
{
	if (!IsValidClientTeam2Alive(bot) || !IsFakeClient(bot))
	{
		return true;
	}
	
	float distance = GetConVarFloat(gc_teleport_bot_distance);
	
	float pos_bot[3];
	GetClientEyePosition(bot, pos_bot);
	
	float pos_survivor[3];
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClientTeam2Alive(i) && !IsFakeClient(i))
		{
			GetClientEyePosition(i, pos_survivor);
				
			if (GetVectorDistance(pos_bot, pos_survivor) <= distance &&
				IsSameFloor(pos_bot[2], pos_survivor[2], 200.0))
			{
				return true;
			}
		}
	}
	
	return false;
}

bool IsSameFloor(float z1, float z2, float floor_heigh)
{
	float z_floor;
	
	z_floor = z1 - z2;
	if (z_floor < 0) {z_floor *= -1;}
						
	if (z_floor <= floor_heigh)
	{
		return true;
	}
	
	return false;
}

void Event_player_attacked(Handle event, const char[] name, bool dontBroadcast)
{
	int victim;
	
	if (!strcmp(name, "player_now_it"))
	{
		victim = GetClientOfUserId(GetEventInt(event, "userid"));
	}
	else
	{
		victim = GetClientOfUserId(GetEventInt(event, "victim"));
	}
	
	if (!IsValidClientTeam2Alive(victim)) {return;}
	
	int survivorid = GetClientSurvivorId(victim);
	if (!survivorid)
	{
		return;
	}
	
	float delay = GetConVarFloat(gc_teleport_bot_threat);
	if (delay <= 0.0)
	{
		RTimerKill(gt_TimerThreat[survivorid]);
				
		return;
	}
	
	if (RTimerIsValid(gt_TimerThreat[survivorid]))
	{
		return;
	}
	
	if (strcmp(name, "player_now_it"))
	{
		int attacker = GetClientOfUserId(GetEventInt(event, "userid"));
		if (!IsValidClientTeam3Alive(attacker)) {return;}
	}
	
	gt_TimerThreat[survivorid] = RTimerCreate(delay, TeleportBotToSurvivor, survivorid, TIMER_FLAG_ROUND_ONLY);
}

void Event_survivor_call_for_help(Handle event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(GetEventInt(event, "userid"));
	if (!IsValidClient(client)) {return;}
	
	int survivorid = GetClientSurvivorId(client);
	if (!survivorid)
	{
		return;
	}
	
	float delay = GetConVarFloat(gc_teleport_bot_rescue);
	if (delay <= 0.0)
	{
		RTimerKill(gt_TimerRescue[survivorid]);
		return;
	}
	
	int entity = GetEventInt(event, "subject");
	if (!IsEntityValid(entity))
	{
		RTimerKill(gt_TimerRescue[survivorid]);
		return;
	}
	
	if (RTimerIsValid(gt_TimerRescue[survivorid]))
	{
		return;
	}
		
	gt_TimerRescue[survivorid] = RTimerCreate(delay, TeleportBotToRescue, EntIndexToEntRef(entity), TIMER_FLAG_ROUND_ONLY);
}

void Event_survivor_rescued(Handle event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(GetEventInt(event, "victim"));
	if (!IsValidClient(victim)) {return;}
	
	int survivorid = GetClientSurvivorId(victim);
	if (!survivorid)
	{
		return;
	}
	
	RTimerKill(gt_TimerRescue[survivorid]);
}

Action TeleportBotToRescue(Handle timer, int ref)
{
	if (gb_vehicle_ready)
	{
		return Plugin_Stop;
	}
	
	int entity = EntRefToEntIndex(ref);
	if (!IsEntityValid(entity))
	{
		return Plugin_Stop;
	}
	
	int client = GetClientFromTimerRescue(ref);
	if (!client)
	{
		return Plugin_Stop;
	}
	
	int bot = GetNearBot(entity);
	if (!bot)
	{
		int flags = RTimerGetFlags(timer);
		flags |= TIMER_REPEAT;
		
		RTimerSetFlags(timer, flags);
		
		RTimerSetInterval(timer, 1.0);
		
		return Plugin_Continue;
	}
	
	float pos_entity[3];
	GetEntPropVector(entity, Prop_Data, "m_vecOrigin", pos_entity);
	
	TeleportClient(bot, pos_entity);
		
	Handle event = CreateEvent("entity_visible");
	if (event != null)
	{ 
		char name[MAX_NAME_LENGTH];
		GetEntPropString(entity, Prop_Data, "m_iName", name, sizeof(name));
		
		SetEventString	(event, "entityname", name);
		SetEventInt		(event, "userid", GetClientUserId(bot));
		SetEventInt		(event, "subject", entity);
				
		FireEvent(event);
	}
	
	return Plugin_Stop;
}

int GetClientFromTimerRescue(int ref)
{
	for (int survivorid = 1; survivorid <= MAX_SURVIVORID; survivorid ++)
	{
		if (RTimerIsValid(gt_TimerRescue[survivorid]) && RTimerGetValue(gt_TimerRescue[survivorid]) == ref)
		{
			return GetClientOfSurvivorId(survivorid);
		}
	}
	
	return 0;
}

void Event_player_released(Handle event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(GetEventInt(event, "victim"));
	if (!IsValidClientTeam2Alive(victim)) {return;}
	
	int survivorid = GetClientSurvivorId(victim);
	if (!survivorid)
	{
		return;
	}
	
	RTimerKill(gt_TimerThreat[survivorid]);
}

void Event_player_hurt(Handle event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(GetEventInt(event, "userid"));
	if (!IsValidClientTeam2Alive(client)) {return;}
	
	int survivorid = GetClientSurvivorId(client);
	if (!survivorid)
	{
		return;
	}
	
	if (IsSurvivorIncapacitated(client) || IsSurvivorHanging(client))
	{
		int bot = gi_help_owner[survivorid];
		if (bot || RTimerIsValid(gt_TimerThreat[survivorid]))
		{
			return;
		}
	}
	else
	{
		return;
	}
		
	float delay = GetConVarFloat(gc_teleport_bot_help);
	if (delay <= 0.0)
	{
		RTimerKill(gt_TimerThreat[survivorid]);
				
		return;
	}
	
	gt_TimerThreat[survivorid] = RTimerCreate(delay, TeleportBotToSurvivor, survivorid, TIMER_FLAG_ROUND_ONLY);
}

void Event_player_need_help(Handle event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(GetEventInt(event, "userid"));
	if (!IsValidClientTeam2Alive(client)) {return;}
	
	int survivorid = GetClientSurvivorId(client);
	if (!survivorid)
	{
		return;
	}
	
	float delay = GetConVarFloat(gc_teleport_bot_help);
	if (delay <= 0.0)
	{
		RTimerKill(gt_TimerThreat[survivorid]);
				
		return;
	}
	
	if (RTimerIsValid(gt_TimerThreat[survivorid]))
	{
		return;
	}
	
	gt_TimerThreat[survivorid] = RTimerCreate(delay, TeleportBotToSurvivor, survivorid, TIMER_FLAG_ROUND_ONLY);
}

void Event_revive_success(Handle event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(GetEventInt(event, "userid"));
	if (!IsValidClientTeam2Alive(client)) {return;}
	
	int survivorid = GetClientSurvivorId(client);
	if (!survivorid)
	{
		return;
	}
	
	RTimerKill(gt_TimerThreat[survivorid]);
}

void TeleportBotToSurvivor(Handle timer, int survivorid)
{
	if (gb_vehicle_ready)
	{
		return;
	}
	
	if (RTimerIsValid(gt_BotHelps[survivorid]))
	{
		return;
	}
	
	int client = GetClientOfSurvivorId(survivorid);
	if (!IsValidClientTeam2Alive(client))
	{
		return;
	}
	
	if (IsSurvivorReviveOwner(client))
	{
		return;
	}
	
	int bot = GetNearBot(client);
	if (!bot)
	{
		return;
	}
	
	if (!HelpState_Set(client, bot))
	{
		return;
	}
	
	float pos_client[3];
	GetTeleportOrigin(client, pos_client);
	
	if (!GetNearTank(client))
	{
		TeleportClient(bot, pos_client);
		
		DataPack pack;
		RTimerDataCreate(0.5, ForceFreeSurvivors, pack, TIMER_FLAG_ROUND_ONLY);
			
		WritePackCell(pack, survivorid);
		WritePackCell(pack, GetClientSurvivorId(bot));
	}
	
	gt_BotHelps[survivorid] = RTimerCreate(1.0, BotHelps, survivorid, TIMER_REPEAT | TIMER_FLAG_ROUND_ONLY);
}

Action BotHelps(Handle timer, int survivorid)
{
	int client 	= GetClientOfSurvivorId(survivorid);
	if (!IsValidClientTeam2Alive(client))
	{
		HelpState_RemoveByClient(client);
		return Plugin_Stop;
	}
	
	if (gb_vehicle_ready)
	{
		HelpState_RemoveByClient(client);
		return Plugin_Stop;
	}
	
	int bot = gi_help_owner[survivorid];
	if (!IsValidClientTeleport(bot) || !IsFakeClient(bot))
	{
		HelpState_Remove(client, bot);
		
		return Plugin_Stop;
	}
		
	if (IsSurvivorReviveOwner(client) && IsSurvivorReviveOwner(client) != bot)
	{
		return Plugin_Stop;
	}
	
	if (GetNearTank(client))
	{
		return Plugin_Continue;
	}
	
	if (IsSurvivorHanging(client) ||
		IsSurvivorIncapacitated(client) ||
		IsSurvivorPounced(client) ||
		IsSurvivorGrabbed(client) ||
		IsSurvivorPummel(client) ||
		IsSurvivorCarry(client) ||
		IsSurvivorJockey(client) ||
		IsSurvivorReviveTarget(bot) == client)
	{
		float pos_client[3];
		GetTeleportOrigin(client, pos_client);		
		
		float pos_bot[3];
		GetClientAbsOrigin(bot, pos_bot);
		
		if (GetVectorDistance(pos_bot, pos_client) > gf_teleport_bot_threat_distance)
		{
			TeleportClient(bot, pos_client);
			
			DataPack pack;
			RTimerDataCreate(0.5, ForceFreeSurvivors, pack, TIMER_FLAG_ROUND_ONLY);
			
			WritePackCell(pack, survivorid);
			WritePackCell(pack, GetClientSurvivorId(bot));
		}
		
		return Plugin_Continue;
	}
	
	HelpState_Remove(client, bot);
	
	return Plugin_Stop;
}

void ForceFreeSurvivors(Handle timer, DataPack pack)
{
	ResetPack(pack);
	
	int victim 	= GetClientOfSurvivorId(ReadPackCell(pack));
	int rescuer = GetClientOfSurvivorId(ReadPackCell(pack));
	
	if (!IsValidClientTeam2Alive(rescuer))
	{
		return;
	}
	
	if (!IsValidClientTeam2Alive(victim))
	{
		return;
	}
	
	int attacker = GetEntPropEnt(victim, Prop_Send, "m_pounceAttacker");
	if (IsValidClientTeam3Alive(attacker))
	{
		ForceDamageAttacker(rescuer, attacker);
		MessageEvent(rescuer, victim);		
			
		return;
	}
	else 
	{
		attacker = GetEntPropEnt(victim, Prop_Send, "m_tongueOwner");
		if (IsValidClientTeam3Alive(attacker))
		{
			ForceDamageAttacker(rescuer, attacker);
			MessageEvent(rescuer, victim);
			
			return;
		}
	}
	
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		return;
	}
	
	attacker = GetEntPropEnt(victim, Prop_Send, "m_pummelAttacker");
	if (IsValidClientTeam3Alive(attacker))
	{
		ForceDamageAttacker(rescuer, attacker);
		MessageEvent(rescuer, victim);
		
		return;
	}
	else
	{
		attacker = GetEntPropEnt(victim, Prop_Send, "m_carryAttacker");
		if (IsValidClientTeam3Alive(attacker))
		{
			ForceDamageAttacker(rescuer, attacker);
			MessageEvent(rescuer, victim);
		}
	}
}

void MessageEvent(int rescuer, int victim)
{
	Handle event1 = CreateEvent("pounce_stopped");
	if (event1 != null)
	{
		SetEventInt(event1, "userid", GetClientUserId(rescuer));
		SetEventInt(event1, "victim", GetClientUserId(victim));
				
		FireEvent(event1);
	}
		
	Handle event2 = CreateEvent("pounce_end");
	if (event2 != null)
	{
		SetEventInt(event2, "userid", GetClientUserId(rescuer));
		SetEventInt(event2, "victim", GetClientUserId(victim));
				
		FireEvent(event2);
	}
}

void ForceDamageAttacker(int rescuer, int attacker)
{
	if (!IsValidClientTeam2Alive(rescuer))
	{
		return;
	}
	
	if (!IsValidClientTeam3Alive(attacker))
	{
		return;
	}
	
	float pos_attacker[3];
	GetClientAbsOrigin(rescuer, pos_attacker);
			
	float pos_rescuer[3];
	GetClientAbsOrigin(rescuer, pos_rescuer);
			
	float ang_spawn[3];
	ang_spawn[1] = GetAngleOrigin_Out(pos_attacker, pos_rescuer);
	
	float dmg = GetEntProp(attacker, Prop_Data, "m_iHealth") * 0.15;
	
	SDKHooks_TakeDamage(attacker, rescuer, rescuer, dmg, DMG_BLAST, -1, ang_spawn, pos_attacker);
}

// pos_1 смотрит от pos_2
float GetAngleOrigin_Out(float pos_1[3], float pos_2[3])
{
	float prepare1 = pos_1[1] - pos_2[1];
	float prepare2 = pos_1[0] - pos_2[0];
		
	float angle = ArcTangent(prepare1 / prepare2) / 0.0174533;
	
	if (pos_2[0] < pos_1[0])
	{
		if (angle > 0.0)
		{
			angle += 180.0;
		}
		else
		{
			angle -= 180.0;
		}
	}
	
	return angle;
}

int GetNearBot(int entity)
{
	if (!IsEntityValid(entity))
	{
		return 0;
	}
	
	float pos_entity[3];
	GetEntityOrigin(entity, pos_entity);
		
	float pos_i[3];
	float near_distance; float distance;	
	
	int near_bot;
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsValidClientTeleport(i) && IsFakeClient(i) &&
			!IsSurvivorHealTarget(i) &&
			!IsSurvivorHealOwner(i) &&
			!IsSurvivorReviveTarget(i))
		{
			GetClientAbsOrigin(i, pos_i);
			
			distance = GetVectorDistance(pos_i, pos_entity);
			
			if (distance <= gf_teleport_bot_threat_distance && IsSameFloor(pos_i[2], pos_entity[2], 100.0))
			{
				return false;
			}
			else if (distance > gf_teleport_bot_threat_distance_max)
			{
				continue;
			}
			
			if (!gi_help_target[GetClientSurvivorId(i)])
			{
				if (!near_distance || near_distance > distance)
				{
					near_distance = distance;
					near_bot = i;
				}
			}
		}
	}
	
	return near_bot;
}

bool IsAllHumansInside(int entity)
{
	if (!IsEntityValid(entity))
	{
		return false;
	}
	
	char classname[MAX_NAME_LENGTH];
	GetEntityClassname(entity, classname, sizeof(classname));
	
	if (strcmp(classname, "trigger_multiple"))
	{
		entity = GetTriggerOfButton(entity);
		if (!entity)
		{
			return false;
		}
	}
	
	int result;
		
	for (int client = 1; client <= MaxClients; client ++)
	{
		if (IsValidClientTeleport(client))
		{
			if (!IsFakeClient(client)) 
			{
				result ++;
				
				if (IsClientInTrigger(client, entity))
				{
					result --;
				}
			}
		}
	}
	
	return (result == 0);
}

bool HelpState_Set(int client, int bot)
{
	int survivorid_client = GetClientSurvivorId(client);
	if (!IsValidClientTeam2Alive(client))
	{
		gi_help_owner[survivorid_client] = 0;
		return false;
	}
	
	int survivorid_bot = GetClientSurvivorId(bot);
	if (!IsValidClientTeam2Alive(bot))
	{
		gi_help_target[survivorid_bot] = 0;
		return false;
	}
	
	gi_help_owner	[survivorid_client] = bot;
	gi_help_target	[survivorid_bot] 	= client;
	
	return true;
}

void HelpState_Remove(int client, int bot)
{
	int survivorid_client = GetClientSurvivorId(client);
	if (survivorid_client)
	{
		gi_help_owner[survivorid_client] = 0;
	}
	
	int survivorid_bot = GetClientSurvivorId(bot);
	if (survivorid_bot)
	{
		gi_help_target	[survivorid_bot] = 0;
	}
}

void HelpState_RemoveByClient(int client)
{
	for (int survivorid_bot = 1; survivorid_bot <= MAX_SURVIVORID; survivorid_bot ++)
	{
		if (gi_help_target[survivorid_bot] == client)
		{
			gi_help_target[survivorid_bot] = 0;
		}
	}
	
	int survivorid_client = GetClientSurvivorId(client);
	if (survivorid_client)
	{
		gi_help_owner[survivorid_client] = 0;
	}
}

int GetNearTank(int client)
{
	if (!IsValidClientTeam2Alive(client))
	{
		return 0;
	}
	
	float pos_client[3];
	GetClientAbsOrigin(client, pos_client);
	
	float pos_i[3];
	
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsPlayerTank(i) && IsPlayerAlive(i))
		{	
			GetClientAbsOrigin(i, pos_i);
			if (GetVectorDistance(pos_client, pos_i) <= 120.0)
			{
				return i;
			}
		}
	}
		
	return 0;
}

void TeleportClient(int client, float pos_teleport[3])
{
	SetEntPropFloat(client, Prop_Send, "m_flFallVelocity", 0.0);
	SetEntityMoveType(client, MOVETYPE_CUSTOM);
		
	RTimerCreate(0.2, ForceClentMoveType, GetClientSurvivorId(client), TIMER_FLAG_ROUND_ONLY);
	
	float vec[3];
	TeleportEntity(client, pos_teleport, vec, vec);
}

void ForceClentMoveType(Handle timer, int survivorid)
{
	int client = GetClientOfSurvivorId(survivorid);
	if (IsValidClient(client))
	{
		SetEntityMoveType(client, MOVETYPE_WALK);
	}
}

// #include <skvtools>

bool IsSurvivorHanging(int client)
{
	return view_as<bool>(GetEntProp(client, Prop_Send, "m_isHangingFromLedge") | GetEntProp(client, Prop_Send, "m_isFallingFromLedge"));
}

bool IsSurvivorIncapacitated(int client)
{
	return view_as<bool>(GetEntProp(client, Prop_Send, "m_isIncapacitated"));
}

int IsSurvivorReviveTarget(int client)
{
	int m_reviveTarget = GetEntPropEnt(client, Prop_Send, "m_reviveTarget");
	if (m_reviveTarget > 0)
	{
		return m_reviveTarget;
	}
	
	return 0;
}

int IsSurvivorReviveOwner(int client)
{
	int m_reviveOwner = GetEntPropEnt(client, Prop_Send, "m_reviveOwner");
	if (m_reviveOwner > 0)
	{
		return m_reviveOwner;
	}
	
	return 0;
}

int IsSurvivorHealTarget(int client)
{
	if (GetEngineVersion() != Engine_Left4Dead)
	{
		return 0;
	}
	
	int m_healTarget = GetEntPropEnt(client, Prop_Send, "m_healTarget");
	if (m_healTarget > 0)
	{
		return m_healTarget;
	}
	
	return 0;
}

int IsSurvivorHealOwner(int client)
{
	if (GetEngineVersion() != Engine_Left4Dead)
	{
		return 0;
	}
	
	int m_healOwner = GetEntPropEnt(client, Prop_Send, "m_healOwner");
	if (m_healOwner > 0)
	{
		return m_healOwner;
	}
	
	return 0;
}

int IsSurvivorPounced(int client)
{
	int attacker = GetEntPropEnt(client, Prop_Send, "m_pounceAttacker");
	if (attacker > 0)
	{
		return attacker;
	}
	
	return 0;
}

int IsSurvivorGrabbed(int client)
{
	int attacker = GetEntPropEnt(client, Prop_Send, "m_tongueOwner");
	if (attacker > 0)
	{
		return attacker;
	}
	
	return 0;
}

int IsSurvivorPummel(int client)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		return 0;
	}
	
	int attacker = GetEntPropEnt(client, Prop_Send, "m_pummelAttacker");
	if (attacker > 0)
	{
		return attacker;
	}
	
	return 0;
}

int IsSurvivorCarry(int client)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		return 0;
	}
	
	int attacker = GetEntPropEnt(client, Prop_Send, "m_carryAttacker");
	if (attacker > 0)
	{
		return attacker;
	}
	
	return 0;
}

int IsSurvivorJockey(int client)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		return 0;
	}
	
	int attacker = GetEntPropEnt(client, Prop_Send, "m_jockeyAttacker");
	if (attacker > 0)
	{
		return attacker;
	}
	
	return 0;
}

/**
 * Проверяет клиента команды 2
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
bool IsValidClientAlive(int client)
{
	if (IsValidClient(client))
	{
		if (IsPlayerAlive(client))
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
bool IsValidClientTeam2Alive(int client)
{
	if (IsValidClientAlive(client))
	{
		if (GetClientTeam(client) == 2)
		{
			return true;
		}
	}
	return false;
}

/**
 * Проверяет клиента команды 3
 *
 * client 			- Client index.
 * return 			- true если client valid и false если нет
 */
bool IsValidClientTeam3Alive(int client)
{
	if (IsValidClientAlive(client))
	{
		if (GetClientTeam(client) == 3)
		{
			return true;
		}
	}
	return false;
}

/**
 * Посылает на сущность действие с регулируемым интервалом
 *
 * entity 			- сущность для передачи последовательности действий
 * input 			- название действия
 * value 			- значение действия (например 1, если на свет передается brightness 1)
 * time_start 		- кол-во секунд, через которое запускается действие
 * time_life 		- кол-во секунд, через которое удаляется сущность, если 0 - то не удаляется
*/
void InputEntity(int entity, char[] input, char[] value = "", float time_start = 0.0, float time_life = 0.0)
{
	if (!IsEntityValid(entity))
	{
		return;
	}
		
	if (!strcmp(input, "Kill") && time_life >= 0)
	{
		InputKill(entity, time_life);
	}
	else
	{
		if (!strlen(value) && !time_start && !time_life)
		{
			AcceptEntityInput(entity, input);
		}
		else
		{
			char temp[PLATFORM_MAX_PATH];
			Format(temp, sizeof(temp), "OnUser1 !self:%s:%s:%f:-1", input, value, time_start);
				
			SetVariantString(temp);
			AcceptEntityInput(entity, "AddOutput");
			AcceptEntityInput(entity, "FireUser1");
		
			if (time_life > 0.0)
			{
				InputKill(entity, time_start + time_life);
			}
		}
	}	
}

/**
 * Удаляет сущность через интервал НЕ УДАЛЯЮТСЯ СУЩНОСТИ МЕНЬШЕ ЧЕМ MaxClients
 *
 * entity 			- сущность, которая удаляется
 * time 			- кол-во секунд, через которое удаляется
*/
void InputKill(int entity, float time = 0.0)
{
	if (!IsEntityValid(entity) || (entity >= 0 && entity <= MaxClients)) {return;}
	
	if (time == 0.0)
	{
		if (HasEntProp(entity, Prop_Data, "m_pParent"))
		{
			if (IsEntityValid(GetEntPropEnt(entity, Prop_Data, "m_pParent")))
			{
				AcceptEntityInput(entity, "ClearParent");
			}
		}
		
		AcceptEntityInput(entity, "Kill");
	}
	else if (time > 0.0)
	{
		static char temp[MAX_NAME_LENGTH];
		
		if (HasEntProp(entity, Prop_Data, "m_pParent"))
		{
			if (IsEntityValid(GetEntPropEnt(entity, Prop_Data, "m_pParent")))
			{
				Format(temp, sizeof(temp), "OnUser4 !self:ClearParent::%f:-1", time);
				SetVariantString(temp);
				AcceptEntityInput(entity, "AddOutput");
			}
		}
		
		Format(temp, sizeof(temp), "OnUser4 !self:Kill::%f:-1", time);
		SetVariantString(temp);
		AcceptEntityInput(entity, "AddOutput");
	
		AcceptEntityInput(entity, "FireUser4");
	}
}

/**
 * перемещает координаты вперед-назад согласно углам
 *
 * vec_origin 		- начальные координаты
 * vec_angles 		- углы
 * distance			- расстояние, если +, то вперед, если минус назад
 */
void MovePos_Forward(float vec_origin[3], float vec_angles[3], float distance)
{
	float direction[3];
		
	GetAngleVectors(vec_angles, direction, NULL_VECTOR, NULL_VECTOR);
	
	vec_origin[0] = vec_origin[0] + direction[0] * distance;
	vec_origin[1] = vec_origin[1] + direction[1] * distance;
	vec_origin[2] = vec_origin[2] + direction[2] * distance;
}

bool IsEntityValid(int entity)
{
	if (entity && IsValidEntity(entity))
	{
		return true;
	}
	
	return false;
}

bool IsPlayerTank(int client)
{
	if (IsValidClient(client)) 
	{
		if (GetEngineVersion() == Engine_Left4Dead && GetEntProp(client, Prop_Send, "m_zombieClass") == 5)
		{
			return true;
		}
		else if (GetEngineVersion() == Engine_Left4Dead2 && GetEntProp(client, Prop_Send, "m_zombieClass") == 8)
		{
			return true;
		}
	}
		
	return false;
}
