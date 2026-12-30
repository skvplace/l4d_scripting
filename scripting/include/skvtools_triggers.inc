
#if defined _skvtools_triggers_included
 #endinput
#endif

#define _skvtools_triggers_included

#define TRIGGERS_VERSION                 "2.7"

methodmap TriggerHook
{
    public TriggerHook(int entity) 
    {
        return view_as<TriggerHook>(entity);
    }
    
    /**
     * Add an entity output hook on a single entity instance
     *
     * @param output        The output name to hook.
     * @param callback      An function pointer.
     * @param once          Only fire this hook once and then remove itself.
     *
     * @return              True on success, false if no valid hook was found.
     *
     * @error               Invalid Entity index, unsupported flags, invalid output, 
     *                      Invalid entireteam in OnEntireTeamStartTouch and 
     *                      OnEntireTeamEndTouch outputs.
     */
    public bool Hook(char[] output, EntityOutput callback, bool once = false)
    {
        return HookSingleTriggerOutput(view_as<int>(this), output, callback, once);
    }
    
    /**
     * Remove a single entity output hook.
     *
     * @param output        The output name to hook.
     * @param callback      An function pointer.
     *
     * @return              True on success, false if no valid hook was found.
     *
     * @error               Invalid Entity index.
     */
    public bool UnHook(char[] output, EntityOutput callback)
    {
        return UnhookSingleTriggerOutput(view_as<int>(this), output, callback);
    }
	
	/**
	 * Retrieves the last touch world coordinates of the trigger.
	 *
	 * @param pos           Vector buffer to store the touch coordinates.
	 *
	 * @return              True on success, false if the trigger has no active data.
	 *
	 * @error               Invalid Entity index.
	 */
	public bool GetTouchPos(float pos[3])
	{
		return GetTriggerTouchPos(view_as<int>(this), pos);
	}
	
	/**
     * Checks whether a client is currently inside a trigger volume.
     * Works with any trigger entity on the map, even if it has no active HookSingleTriggerOutput hooks.
     *
     * @param client        Client index.
     * @param trigger       Trigger entity index.
     * @param pos           Optional vector buffer to store the touch/origin coordinates if inside.
     *
     * @return              True if the client is inside the trigger, false otherwise.
     */
    public bool InTrigger(int client, float pos[3] = NULL_VECTOR)
    {
        return IsClientInTrigger(client, view_as<int>(this), pos);
    }
}

/**
 * Add an entity output hook on a single entity instance
 *
 * @param entity        The trigger index on which to add a hook.
 * @param output        The output name to hook.
 * @param callback      An function pointer.
 * @param once          Only fire this hook once and then remove itself.
 *
 * @return              True on success, false if no valid hook was found.
 *
 * @error               Invalid Entity index, unsupported flags, invalid output, 
 *                      Invalid entireteam in OnEntireTeamStartTouch and 
 *                      OnEntireTeamEndTouch outputs.
 */
native bool HookSingleTriggerOutput(int entity, char[] output, EntityOutput callback, bool once = false);

/**
 * Remove a single entity output hook.
 *
 * @param entity        The trigger index on which to remove the hook.
 * @param output        The output name to hook.
 * @param callback      An function pointer.
 *
 * @return              True on success, false if no valid hook was found.
 *
 * @error               Invalid Entity index.
 */
native bool UnhookSingleTriggerOutput(int entity, char[] output, EntityOutput callback);

/**
 * Retrieves the last touch world coordinates of a trigger.
 *
 * @param entity        The trigger entity index.
 * @param pos           Vector buffer to store the touch coordinates.
 *
 * @return              True on success, false if the trigger has no active data.
 *
 * @error               Invalid Entity index.
 */
native bool GetTriggerTouchPos(int entity, float pos[3]);

/**
 * Checks whether a client is currently inside a trigger volume.
 * Works with any trigger entity on the map, even if it has no active HookSingleTriggerOutput hooks.
 *
 * @param client        Client index.
 * @param trigger       Trigger entity index.
 * @param pos           Optional vector buffer to store the touch/origin coordinates if inside.
 *
 * @return              True if the client is inside the trigger, false otherwise.
 */
native bool IsClientInTrigger(int client, int trigger, float pos[3] = NULL_VECTOR);
