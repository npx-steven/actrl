import argparse
import asyncio
import json
import sys
from dataclasses import asdict

import aiohttp
from gehomesdk import GeException

from ge_ac.accounts import account_from_env
from ge_ac.controller import AcController, CommandRejectedError, LoginRequiredError, MODES, FAN_SPEEDS

def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="ac", description="Control GE Air Conditioner")
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("login", help="Log in to SmartHQ and save the login in Keychain")

    p_status = sub.add_parser("status", help="Show the AC's current status")
    p_status.add_argument("--json", action="store_true", help="Print status as JSON")

    p_power = sub.add_parser("power", help="Turn the AC on or off")
    p_power.add_argument("state", choices=["on", "off"])

    p_set = sub.add_parser("set", help="Set target Temperature")
    p_set.add_argument("temp", type=int)

    p_mode = sub.add_parser("mode", help="Change AC Mode")
    p_mode.add_argument("mode", choices=list(MODES))

    p_fan = sub.add_parser("fan", help="Change AC fan speed")
    p_fan.add_argument("speed", choices=list(FAN_SPEEDS))

    return parser

async def prompt_code() -> str:
    # stderr keeps the prompt out of `ac status --json` output
    print("Enter the verification code you received: ", end="", file=sys.stderr, flush=True)
    return input().strip()

async def run(args: argparse.Namespace) -> None:
    ac = AcController(account_from_env(), prompt_code=prompt_code)

    if args.command == "login":
        await ac.login()
        print("Logged in to SmartHQ")
        return

    try:
        await ac.connect()

        if args.command == "status":
            status = await ac.get_status()
            if args.json:
                print(json.dumps(asdict(status)))
            else:
                power = "On" if status.power else "Off"
                target, room = (
                    "not reported" if t is None else f"{t}°F"
                    for t in (status.target_temp, status.room_temp)
                )
                print(
                    f"power: {power} · mode: {status.mode} · fan speed: {status.fan_speed} · "
                    f"target {target} · room {room}"
                )

        elif args.command == "power":
            t = await ac.set_power(args.state == "on")
            print(f"Power {args.state} (confirmed in {t:.1f}s)")

        elif args.command == "set":
            t = await ac.set_temp(args.temp)
            print(f"Target set to {args.temp}°F (confirmed in {t:.1f}s)")

        elif args.command == "mode":
            t = await ac.set_mode(args.mode)
            print(f"Mode set to {args.mode} (confirmed in {t:.1f}s)")

        elif args.command == "fan":
            t = await ac.set_fan_speed(args.speed)
            print(f"Fan set to {args.speed} (confirmed in {t:.1f}s)")

    finally:
        await ac.disconnect()

def main() -> None:
    args = build_parser().parse_args()
    try:
        asyncio.run(run(args))
    except LoginRequiredError as e:
        print(f"Error: {e}. Run: ac login", file=sys.stderr)
        sys.exit(1)
    except (
        ValueError,
        TimeoutError,
        ConnectionError,
        CommandRejectedError,
        GeException,
        aiohttp.ClientError,
    ) as e:
        print(f"Error: {str(e) or type(e).__name__}", file=sys.stderr)
        sys.exit(1)

if __name__ == "__main__":
    main()