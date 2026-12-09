
#if defined _skvtools_rtimers_included
 #endinput
#endif

#define _skvtools_rtimers_included

#include <version>

// tx to @Localia and @Dragokas
#if SOURCEMOD_V_MAJOR > 1 || \
    (SOURCEMOD_V_MAJOR == 1 && SOURCEMOD_V_MINOR > 13) || \
    (SOURCEMOD_V_MAJOR == 1 && SOURCEMOD_V_MINOR == 13 && SOURCEMOD_V_REV >= 7304)
    
    native bool IsValidHandle(Handle hndl);

#endif 

#define RTIMERS_VERSION 				"2.2"

#define TIMER_FLAG_NO_ROUNDCHANGE   	(1<<10)	/* < Timer will not carry over event round_end */
#define TIMER_FLAG_NO_MAPTRANSIT   		(1<<11)	/* < Timer will not carry over event map_transition */
#define TIMER_FLAG_NO_FINALEWIN   		(1<<12)	/* < Timer will not carry over event finale_win */

#define TIMER_FLAG_ROUND_ONLY 			(TIMER_FLAG_NO_ROUNDCHANGE | TIMER_FLAG_NO_MAPTRANSIT | TIMER_FLAG_NO_FINALEWIN)

/**
 * Any of the following prototypes will work for a timed function.
 */
typeset RTimerCallback
{
	/**
	 * Called when the timer interval has elapsed.
	 *
	 * @param timer     Handle to the timer object.
	 * @param data      Handle or value passed when timer was created.
	 *
	 * @return          Plugin_Stop to stop a repeating timer, any other value for
	 *                  default behavior.
	 *                  Ignored for non-repeating timers (use void return type).
	 */
	function Action(Handle timer, any data);

	/**
	 * Called when the timer interval has elapsed.
	 * For repeating timers, use the callback with return value.
	 *
	 * @param timer     Handle to the timer object.
	 * @param data      Handle or value passed when timer was created.
	 */
	function void(Handle timer, any data);

	/**
	 * Called when the timer interval has elapsed.
	 *
	 * @param timer     Handle to the timer object.
	 *
	 * @return          Plugin_Stop to stop a repeating timer, any other value for
	 *                  default behavior.
	 *                  Ignored for non-repeating timers (use void return type).
	 */
	function Action(Handle timer);
	
	/**
	 * Called when the timer interval has elapsed.
	 * For repeating timers, use the callback with return value.
	 *
	 * @param timer     Handle to the timer object.
	 */
	function void(Handle timer);
};

methodmap RTimer
{
	public RTimer(Handle timer) 
	{
		return view_as<RTimer>(timer);
	}
	
	/**
	 * Creates a round timer. Calling CloseHandle() or delete or RTimerKill on a timer will end the timer.
	 *
	 * @param interval      Timer interval in seconds.
	 * @param func          Function to execute once the given interval has elapsed.
	 * @param value         Any value (int or float) passed when creating the timer. 
	 *                      If a handle is passed, it must be deleted in the callback
	 *                      function or the TIMER_DATA_HNDL_CLOSE flag must be specified.
	 * @param flags         Timer flags.
	 *
	 * @return              Handle to the timer object. You do not need to call CloseHandle(). 
	 *                      If the timer could  not be created, INVALID_HANDLE will be returned.
	 *
	 * @error               Attempt to create a timer outside of a round or the array size is not sufficient.
	*/
	public static Handle Create(float interval, RTimerCallback func, any value = 0, int flags = 0)
	{
		return RTimerCreate(interval, func, value, flags);
	}
	
	/**
	 * Creates a round timer associated with a new datapack, and returns the datapack.
	 * The datapack is automatically freed when the timer ends.
     * The position of the datapack is not reset or changed for the timer function.
	 *
	 * @param interval      Timer interval in seconds.
	 * @param func          Function to execute once the given interval has elapsed.
	 * @param datapack      DataPack passed when creating the timer, 
	 *                      you do not need to call CloseHandle().
	 * @param flags         Timer flags.
	 *
	 * @return              Handle to the timer object. You do not need to call CloseHandle(). 
	 *                      If the timer could  not be created, INVALID_HANDLE will be returned.
	 *
	 * @error               Attempt to create a timer outside of a round or the array size is not sufficient.
	*/
	public static Handle DataCreate(float interval, RTimerCallback func, DataPack &datapack, int flags = 0)
	{
		return RTimerDataCreate(interval, func, datapack, flags);
	}
	
	/**
	 * Checks if the timer is valid
	*/
	property bool IsValid 
	{
		public get()
		{
			return RTimerIsValid(view_as<Handle>(this));
		}
	}
	
	/**
	 * Starts the timer manually to call the corresponding function 
	 * and sets it to NULL if the TIMER_REPEAT flag is missing 
	 * or the timed function returned Plugin_Stop.
	 *
	 * @param timer         Handle to the timer object.
	 * @param reset         If reset is true, the elapsed time counter is reset
	 *                      so the full interval must pass again.
	*/
	public static bool Trigger(Handle &timer, bool reset = false)
	{
		return RTimerTrigger(timer, reset);
	}
	
	/**
	 * Removes the timer.
	 *
	 * @param timer         Timer Handle to kill.
	 * @param autoClose     If autoClose is true, the data that was passed to CreateTimer() will 
	 *                      be closed as a handle if TIMER_DATA_HNDL_CLOSE was not specified.
	 *
	 * @error               Invalid timer handle or invalid data handle.
	*/
	public static bool Kill(Handle &timer, bool autoClose = false)
	{
		return RTimerKill(timer, autoClose);
	}
	
	/**
	 * Pauses the timer.
	 *
	 * @param pause         1 and the timer is paused and 0 is unpaused.
	*/
	public bool Pause(int pause)
	{
		return RTimerPause(view_as<Handle>(this), pause);
	}
	
	/**
	 * Returns the remaining time, or 0 if unsuccessful.
	*/
	public float GetRemaining()
	{
		return RTimerGetRemaining(view_as<Handle>(this));
	}
	
	/**
	 * Returns the game time the timer was created, or 0 if unsuccessful.
	*/
	public float Time()
	{
		return RTimerGetTime(view_as<Handle>(this));
	}
	
	/**
	 * Returns the timer interval, or 0 if unsuccessful.
	*/
	public float GetInterval()
	{
		return RTimerGetInterval(view_as<Handle>(this));
	}
	
	/**
	 * Sets a new timer interval.
	 *
	 * @param interval      Interval in seconds.
	 * 
	 * @error               The new interval cannot be a negative number. 
	*/
	public bool SetInterval(float interval)
	{
		return RTimerSetInterval(view_as<Handle>(this), interval);
	}
	
	/**
	 * Returns the timer flags, or -1 if unsuccessful.
	*/
	public int GetFlags()
	{
		return RTimerGetFlags(view_as<Handle>(this));
	}
	
	/**
	 * Sets the timer flags.
	 *
	 * @param flags         Flags.
	*/
	public bool SetFlags(int flags)
	{
		return RTimerSetFlags(view_as<Handle>(this), flags);
	}
	
	/**
	 * Returns the value passed to the timer callback function, or 0 if unsuccessful.
	*/
	public any GetValue()
	{
		return RTimerGetValue(view_as<Handle>(this));
	}
	
	/**
	 * Sets a new timer value.
	 *
	 * @param value         Any value.
	*/
	public bool SetValue(any value)
	{
		return RTimerSetValue(view_as<Handle>(this), value);
	}
	
	/**
	 * Adds a timer interval (for repeating timers, until the next expiration).
	 *
	 * @param seconds       Number of seconds.
	 * 
	 * @error               The added value is less than 0.
	*/
	public bool AddInterval(float interval)
	{
		return RTimerAddInterval(view_as<Handle>(this), interval);
	}
	
	/**
	 * Decrements the timer interval (for repeating timers, until the next expiration), 
	 * if the received interval is less than 0, the timer fires.
	 *
	 * @param seconds       Number of seconds.
	 * 
	 * @error               The subtrahend value is less than 0.
	*/
	public bool SubInterval(float interval)
	{
		return RTimerSubInterval(view_as<Handle>(this), interval);
	}
	
	/**
	 * Shift the timer's expiration
	 *
	 * @param seconds       Number of seconds.
	*/
	public bool Shift(float interval)
	{
		return RTimerShift(view_as<Handle>(this), interval);
	}
}

/**
 * Creates a round timer. Calling CloseHandle() or delete or RTimerKill on a timer will end the timer.
 *
 * @param interval      Timer interval in seconds.
 * @param func          Function to execute once the given interval has elapsed.
 * @param value         Any value (int or float) passed when creating the timer. 
 *                      If a handle is passed, it must be deleted in the callback
 *                      function or the TIMER_DATA_HNDL_CLOSE flag must be specified.
 * @param flags         Timer flags.
 *
 * @return              Handle to the timer object. You do not need to call CloseHandle(). 
 *                      If the timer could  not be created, INVALID_HANDLE will be returned.
 *
 * @error               Attempt to create a timer outside of a round or the array size is not sufficient.
*/

stock Handle RTimerCreate(float interval, RTimerCallback func, any value = 0, int flags = 0)
{
	Handle hTimer = CreateDataPack();
	if (CreateRTimer(interval, func, value, flags, RTimerClose, hTimer, GetMyHandle()))
	{
		return hTimer;
	}
	
	delete hTimer;
	
	if (flags & TIMER_DATA_HNDL_CLOSE)
	{
		delete view_as<Handle>(value);
	}
	
	return null;
}

/**
 * Creates a round timer associated with a new datapack, and returns the datapack.
 * The datapack is automatically freed when the timer ends.
 * The position of the datapack is not reset or changed for the timer function.
 *
 * @param interval      Timer interval in seconds.
 * @param func          Function to execute once the given interval has elapsed.
 * @param datapack      DataPack passed when creating the timer, 
 *                      you do not need to call CloseHandle().
 * @param flags         Timer flags.
 *
 * @return              Handle to the timer object. You do not need to call CloseHandle(). 
 *                      If the timer could  not be created, INVALID_HANDLE will be returned.
 *
 * @error               Attempt to create a timer outside of a round or the array size is not sufficient.
*/
stock Handle RTimerDataCreate(float interval, RTimerCallback func, DataPack &datapack, int flags = 0)
{
	datapack = CreateDataPack();
	flags |= TIMER_DATA_HNDL_CLOSE;
	
	Handle hTimer = CreateDataPack();
	if (CreateRTimer(interval, func, datapack, flags, RTimerClose, hTimer, GetMyHandle()))
	{
		return hTimer;
	}
	
	delete datapack;
	delete hTimer;
			
	return null;
}

/**
 * Checks if the timer is valid
 *
 * @param timer         Handle to the timer object.
*/
native bool RTimerIsValid(Handle timer);

/**
 * Starts the timer manually to call the corresponding function 
 * and sets it to NULL if the TIMER_REPEAT flag is missing 
 * or the timed function returned Plugin_Stop.
 *
 * @param timer         Handle to the timer object.
 * @param reset         If reset is true, the elapsed time counter is reset
 *                      so the full interval must pass again.
*/
stock bool RTimerTrigger(Handle &timer, bool reset = false)
{
	int iResult = TriggerRTimer(timer, reset);
	if (iResult >= 0)
	{
		if (iResult == view_as<int>(Plugin_Stop))
		{
			timer = null;
		}
		
		return true;
	}
	
	return false;
}

/**
 * Removes the timer.
 *
 * @param timer         Timer Handle to kill.
 * @param autoClose     If autoClose is true, the data that was passed to CreateTimer() will 
 *                      be closed as a handle if TIMER_DATA_HNDL_CLOSE was not specified.
 *
 * @error               Invalid timer handle or invalid data handle.
*/
stock bool RTimerKill(Handle &timer, bool autoClose = false)
{
	if (autoClose)
	{
		int iFlags = RTimerGetFlags(timer);
		iFlags |= TIMER_DATA_HNDL_CLOSE;
		
		RTimerSetFlags(timer, iFlags);
	}
	
	if (RTimerRemove(timer))
	{
		timer = null;
		return true;
	}
	
	timer = null;
	return false;
}

/**
 * Pauses the timer.
 *
 * @param timer         Handle to the timer object.
 * @param pause         1 and the timer is paused and 0 is unpaused.
*/
native bool RTimerPause(Handle timer, int pause);

/**
 * Returns the remaining time, or 0 if unsuccessful.
 *
 * @param timer         Handle to the timer object.
*/
native float RTimerGetRemaining(Handle timer);

/**
 * Returns the game time the timer was created, or 0 if unsuccessful.
 *
 * @param timer         Handle to the timer object.
*/
native float RTimerGetTime(Handle timer);

/**
 * Returns the timer interval, or 0 if unsuccessful.
 *
 * @param timer         Handle to the timer object.
*/
native float RTimerGetInterval(Handle timer);

/**
 * Sets a new timer interval.
 *
 * @param timer         Handle to the timer object.
 * @param interval      Interval in seconds.
 * 
 * @error               The new interval cannot be a negative number. 
*/
native bool RTimerSetInterval(Handle timer, float interval);

/**
 * Returns the timer flags, or -1 if unsuccessful.
 *
 * @param timer         Handle to the timer object.
*/
native int RTimerGetFlags(Handle timer); 

/**
 * Sets the timer flags.
 *
 * @param timer         Handle to the timer object.
 * @param flags         Flags.
*/
native bool RTimerSetFlags(Handle timer, int flags);

/**
 * Returns the value passed to the timer callback function, or 0 if unsuccessful.
 *
 * @param timer         Handle to the timer object.
*/
native any RTimerGetValue(Handle timer); 

/**
 * Sets a new timer value.
 *
 * @param timer         Handle to the timer object.
 * @param value         Any value.
*/
stock bool RTimerSetValue(Handle timer, any value)
{
	if (RTimerGetFlags(timer) & TIMER_DATA_HNDL_CLOSE)
	{
		delete view_as<Handle>(RTimerGetValue(timer));
	}
	
	return RTimerValueSet(timer, value);
}

/**
 * Adds a timer interval (for repeating timers, until the next expiration).
 *
 * @param timer         Handle to the timer object.
 * @param seconds       Number of seconds.
 * 
 * @error               The added value is less than 0.
*/
native bool RTimerAddInterval(Handle timer, float seconds);

/**
 * Decrements the timer interval (for repeating timers, until the next expiration), 
 * if the received interval is less than 0, the timer fires.
 *
 * @param timer         Handle to the timer object.
 * @param seconds       Number of seconds.
 * 
 * @error               The subtrahend value is less than 0.
*/
native bool RTimerSubInterval(Handle timer, float seconds);

/**
 * Shift the timer's expiration
 *
 * @param timer         Handle to the timer object.
 * @param seconds       Number of seconds.
*/
native bool RTimerShift(Handle timer, float seconds);

/**
 * Warning! 
 * The functions described below are designed only to support the native functions described above. 
 * Using them directly does not guarantee proper operation!
*/

/**
 * Creates a round timer.
 *
 * @param interval      Timer interval in seconds.
 * @param func          Function to execute once the given interval has elapsed.
 * @param value         Any value (int or float) passed when creating the timer 
 *                      if a Handle is passed, it must be removed in the callback.
 * @param flags         Timer flags.
 * @param func_close    Handle deletion callback function (RTimerClose).
 * @param timer         Handle to the timer object.
 * @param plugin        Handle to the plugin object.
 *
 * @return              true or false if unsuccessful. You do not need to call delete view_as<Handle>(). 
 *                      If the timer could  not be created, INVALID_HANDLE will be returned.
 *
 * @error               Attempt to create a timer outside of a round.
*/
native bool CreateRTimer(float interval, RTimerCallback func, any value = 0, int flags = 0, Function func_close, Handle timer, Handle plugin);

/**
 * Removes the timer.
 *
 * @param timer         Handle to the timer object.
*/
native bool RTimerRemove(Handle timer);

/**
 * Sets a new timer value.
 *
 * @param timer         Handle to the timer object.
 * @param value         If a Handle type value is passed, you must dispose of it yourself 
 *                      in the callback function.
*/
native bool RTimerValueSet(Handle timer, any value);

/**
 * Closes the timer and deletes the data if the TIMER_DATA_HNDL_CLOSE flag was set.
 *
 * @param timer         Handle to the timer object.
 * @param data          Handle passed when creating the timer.
 * @param flags         Timer flags.
 *
 * @error               Invalid timer handle or invalid data handle.
*/
void RTimerClose(Handle timer, any data, int flags)
{
	if (timer != null)
	{
		delete timer;
	}
	
	if (flags & TIMER_DATA_HNDL_CLOSE)
	{
		if (data)
		{
			delete view_as<Handle>(data);
		}
	}
}

/**
 * Starts the timer manually to call the corresponding function 
 *
 * @param timer         Handle to the timer object.
 * @param reset         If reset is true, the elapsed time counter is reset
 *                      so the full interval must pass again.
*/
native int TriggerRTimer(Handle timer, bool reset = false);
