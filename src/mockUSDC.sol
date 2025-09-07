// contracts/MockUSDC.sol
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

contract MockUSDC is ERC20, Ownable {
    constructor() ERC20("Mock USD Coin", "USDC") Ownable(msg.sender) {
        _mint(msg.sender, 10_000_000 * 10**6); // 10M USDC
    }
    
    function decimals() public pure override returns (uint8) {
        return 6;
    }
    
    function mint(address to, uint256 amount) public onlyOwner {
        _mint(to, amount);
    }
    
    function faucet() public {
        require(balanceOf(msg.sender) < 1000 * 10**6, "Already have enough");
        _mint(msg.sender, 1000 * 10**6); // Give 1000 USDC
    }
    
    function balanceOfFormatted(address account) public view returns (string memory) {
        uint256 balance = balanceOf(account);
        return string(abi.encodePacked(
            _toString(balance / 10**6), 
            ".", 
            _toString((balance % 10**6) / 10**4), 
            " USDC"
        ));
    }
    
    function _toString(uint256 value) internal pure returns (string memory) {
        if (value == 0) return "0";
        
        uint256 temp = value;
        uint256 digits;
        while (temp != 0) {
            digits++;
            temp /= 10;
        }
        
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            digits -= 1;
            buffer[digits] = bytes1(uint8(48 + uint256(value % 10)));
            value /= 10;
        }
        
        return string(buffer);
    }
}